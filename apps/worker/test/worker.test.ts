import { execSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import pg from 'pg';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { deletionConsumer } from '../src/deletion.js';
import { replayDeadLetter, runOnce, type Consumer } from '../src/outbox.js';

const status = JSON.parse(execSync('supabase status -o json', { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }));
const admin = { apikey: status.SECRET_KEY as string, authorization: `Bearer ${status.SERVICE_ROLE_KEY}`, 'content-type': 'application/json' };
let pool: pg.Pool;

async function makeUser(): Promise<string> {
  const r = await fetch(`${status.API_URL}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email: `w${randomUUID()}@test.local`, password: randomUUID(), email_confirm: true }) });
  return ((await r.json()) as { id: string }).id;
}
const emit = async (type: string, payload: object = {}) => {
  const id = randomUUID();
  await pool.query('insert into public.outbox_events (event_id, event_type, aggregate_id, aggregate_version, payload) values ($1,$2,$3,1,$4)', [id, type, randomUUID(), JSON.stringify(payload)]);
  return id;
};
const state = (id: string) => pool.query('select processed_at, dead_letter_reason, attempts, lease_until from public.outbox_events where event_id = $1', [id]).then((r) => r.rows[0]);

beforeAll(() => { pool = new pg.Pool({ connectionString: status.DB_URL }); });
afterAll(() => pool.end());
beforeEach(async () => { await pool.query("update public.outbox_events set processed_at = now() where processed_at is null and dead_letter_reason is null and event_type like 'test.%'"); });

describe('outbox consumer', () => {
  it('applies the effect once even when the event is redelivered', async () => {
    let runs = 0;
    const name = `t-${randomUUID()}`;
    const c: Consumer = { name, eventType: 'test.dup', handle: async () => { runs++; } };
    const id = await emit('test.dup');
    await runOnce(pool, [c]);
    await pool.query('update public.outbox_events set processed_at = null, lease_until = null where event_id = $1', [id]);
    await runOnce(pool, [c]);
    expect(runs).toBe(1);
    expect((await state(id)).processed_at).not.toBeNull();
  });

  it('rolls back a crashed handler, leaves no dedupe row, and succeeds on retry', async () => {
    const name = `t-${randomUUID()}`;
    let fail = true;
    const c: Consumer = { name, eventType: 'test.crash', handle: async (_e, cl) => { await cl.query("insert into public.audit_log (action) values ('partial-effect')"); if (fail) throw new Error('boom'); } };
    const id = await emit('test.crash');
    const before = (await pool.query("select count(*)::int n from public.audit_log where action='partial-effect'")).rows[0].n;
    const r1 = await runOnce(pool, [c]);
    expect(r1.failed).toBe(1);
    expect((await pool.query('select count(*)::int n from public.consumed_events where consumer = $1', [name])).rows[0].n).toBe(0);
    expect((await pool.query("select count(*)::int n from public.audit_log where action='partial-effect'")).rows[0].n).toBe(before);
    fail = false;
    await pool.query('update public.outbox_events set lease_until = null where event_id = $1', [id]);
    const r2 = await runOnce(pool, [c]);
    expect(r2.processed).toBe(1);
    expect((await pool.query("select count(*)::int n from public.audit_log where action='partial-effect'")).rows[0].n).toBe(before + 1);
  });

  it('does not claim leased events, dead-letters after max attempts, and supports replay', async () => {
    const c: Consumer = { name: `t-${randomUUID()}`, eventType: 'test.poison', handle: async () => { throw new Error('always'); } };
    const id = await emit('test.poison');
    for (let i = 0; i < 3; i++) {
      await runOnce(pool, [c], { maxAttempts: 3 });
      expect((await runOnce(pool, [c], { maxAttempts: 3 })).failed).toBe(0); // still leased
      await pool.query('update public.outbox_events set lease_until = null where event_id = $1', [id]);
    }
    const s = await state(id);
    expect(s.dead_letter_reason).toMatch(/Error/);
    expect((await runOnce(pool, [c])).processed).toBe(0);
    await replayDeadLetter(pool, id);
    expect((await state(id)).dead_letter_reason).toBeNull();
  });

  it('claims disjoint events under concurrent workers', async () => {
    const ids: string[] = await Promise.all(Array.from({ length: 12 }, () => emit('test.parallel')));
    const seen: string[] = [];
    const c: Consumer = { name: `t-${randomUUID()}`, eventType: 'test.parallel', handle: async (e) => { seen.push(e.event_id); } };
    await Promise.all([runOnce(pool, [c], { batch: 5 }), runOnce(pool, [c], { batch: 5 }), runOnce(pool, [c], { batch: 5 })]);
    expect(new Set(seen).size).toBe(seen.length);
    expect(seen.every((s) => ids.includes(s))).toBe(true);
  });
});

describe('account deletion', () => {
  it('erases every owned row and the auth user, and records evidence', async () => {
    const uid = await makeUser();
    const other = await makeUser();
    const ex = randomUUID();
    await pool.query("insert into public.exercises (id, slug, name, pattern, difficulty, status) values ($1,$2,'X','squat','beginner','published')", [ex, `x-${ex}`]);
    for (const u of [uid, other]) {
      const w = randomUUID(), s = randomUUID();
      await pool.query("insert into public.profiles (owner_id) values ($1)", [u]);
      await pool.query("insert into public.workout_sessions (id, owner_id, title, started_at, client_operation_id) values ($1,$2,'t',now(),$3)", [w, u, randomUUID()]);
      await pool.query("insert into public.workout_sets (id, owner_id, workout_id, exercise_id, set_index, reps, unit, source, performed_at, client_operation_id) values ($1,$2,$3,$4,0,5,'kg','manual',now(),$5)", [s, u, w, ex, randomUUID()]);
      await pool.query("insert into public.rep_events (owner_id, set_id, seq, at_ms, provenance) values ($1,$2,1,100,'camera')", [u, s]);
      await pool.query("insert into public.consent_events (owner_id, purpose, granted, policy_version, client_operation_id) values ($1,'analytics',true,'v1',$2)", [u, randomUUID()]);
    }
    // request as the user (RLS path), exactly like the API will
    const c = await pool.connect();
    const reqId = randomUUID();
    await c.query('begin');
    await c.query('set local role authenticated');
    await c.query("select set_config('request.jwt.claims', $1, true)", [JSON.stringify({ sub: uid, role: 'authenticated' })]);
    await c.query("insert into public.deletion_requests (id, owner_id, client_operation_id) values ($1,$2,$3)", [reqId, uid, randomUUID()]);
    await c.query('commit');
    c.release();

    const r = await runOnce(pool, [deletionConsumer()]);
    expect(r.processed).toBeGreaterThanOrEqual(1);

    for (const t of ['profiles', 'workout_sessions', 'workout_sets', 'rep_events', 'consent_events']) {
      expect((await pool.query(`select count(*)::int n from public.${t} where owner_id = $1`, [uid])).rows[0].n).toBe(0);
      expect((await pool.query(`select count(*)::int n from public.${t} where owner_id = $1`, [other])).rows[0].n).toBeGreaterThan(0);
    }
    expect((await pool.query('select count(*)::int n from auth.users where id = $1', [uid])).rows[0].n).toBe(0);
    expect((await pool.query('select count(*)::int n from auth.users where id = $1', [other])).rows[0].n).toBe(1);
    const dr = (await pool.query('select status, steps, completed_at from public.deletion_requests where id = $1', [reqId])).rows[0];
    expect(dr.status).toBe('completed');
    expect(dr.completed_at).not.toBeNull();
    expect(dr.steps.map((s: { step: string }) => s.step)).toEqual(expect.arrayContaining(['storage', 'workout_sets', 'auth_user']));
  });

  it('a user cannot create a deletion request for someone else', async () => {
    const a = await makeUser(), b = await makeUser();
    const c = await pool.connect();
    await c.query('begin');
    await c.query('set local role authenticated');
    await c.query("select set_config('request.jwt.claims', $1, true)", [JSON.stringify({ sub: a, role: 'authenticated' })]);
    await expect(c.query("insert into public.deletion_requests (owner_id, client_operation_id) values ($1,$2)", [b, randomUUID()])).rejects.toMatchObject({ code: '42501' });
    await c.query('rollback');
    c.release();
  });
});
