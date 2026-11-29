import { execSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import pg from 'pg';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import type { FastifyInstance } from 'fastify';
import { buildApp } from '../src/app.js';
import { jwksVerifier } from '../src/auth.js';

const status = JSON.parse(execSync('supabase status -o json', { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }));
const API = status.API_URL as string;
const admin = { apikey: status.SECRET_KEY as string, authorization: `Bearer ${status.SERVICE_ROLE_KEY}`, 'content-type': 'application/json' };
async function makeUser() {
  const email = `s${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool;
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });
const match = (v: number) => ({ 'if-match': `"${v}"` });
const today = () => new Date().toISOString().slice(0, 10);

const schedule = (u: { token: string }, key = idem(), body: Record<string, unknown> = {}) =>
  app.inject({ method: 'POST', url: '/v1/calendar/schedule', headers: h(u, key), payload: { id: randomUUID(), local_date: '2026-03-10', title: 'Session', ...body } });
const calendar = (u: { token: string }, month: string) => app.inject({ method: 'GET', url: `/v1/calendar?month=${month}`, headers: h(u) });
const patch = (u: { token: string }, id: string, v: number, body: Record<string, unknown>) =>
  app.inject({ method: 'PATCH', url: `/v1/calendar/${id}`, headers: h(u, { ...idem(), ...match(v) }), payload: body });
const del = (u: { token: string }, id: string, v: number) =>
  app.inject({ method: 'DELETE', url: `/v1/calendar/${id}`, headers: h(u, { ...idem(), ...match(v) }) });
const streak = (u: { token: string }) => app.inject({ method: 'GET', url: '/v1/streak?tz=UTC&target=1', headers: h(u) });
const completedWorkout = async (u: { token: string }, started_at: string) => {
  const w = (await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(u, idem()), payload: { id: randomUUID(), title: 'Done', started_at } })).json().data;
  await app.inject({ method: 'PATCH', url: `/v1/workouts/${w.id}`, headers: h(u, { ...idem(), ...match(1) }), payload: { status: 'completed' } });
  return w;
};

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
});
afterAll(async () => { await app.close(); await pool.end(); });

describe('workout calendar (F18)', () => {
  it('schedule -> reschedule -> skip flow, and the month window excludes adjacent months', async () => {
    const a = await makeUser();
    await schedule(a, idem(), { local_date: '2026-02-28', title: 'Feb entry' });
    const m1 = (await schedule(a, idem(), { local_date: '2026-03-01', title: 'Early March' })).json().data;
    const m2 = (await schedule(a, idem(), { local_date: '2026-03-31', title: 'Late March' })).json().data;
    await schedule(a, idem(), { local_date: '2026-04-01', title: 'April entry' });

    const inside = (await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(a, idem()), payload: { id: randomUUID(), title: 'March run', started_at: '2026-03-15T10:00:00Z' } })).json().data;
    await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(a, idem()), payload: { id: randomUUID(), title: 'April run', started_at: '2026-04-02T10:00:00Z' } });

    const cal = (await calendar(a, '2026-03')).json().data;
    expect(cal.month).toBe('2026-03');
    expect(cal.scheduled.map((x: { id: string }) => x.id).sort()).toEqual([m1.id, m2.id].sort()); // Feb/April entries excluded
    expect(cal.workouts.map((x: { id: string }) => x.id)).toEqual([inside.id]); // April workout excluded
    expect(cal.scheduled[0]).toMatchObject({ owner_id: a.id, status: 'planned', plan_id: null, workout_session_id: null });

    const rs = await patch(a, m1.id, 1, { status: 'rescheduled', local_date: '2026-03-20' });
    expect(rs.statusCode).toBe(200);
    expect(rs.json().data).toMatchObject({ status: 'rescheduled', local_date: '2026-03-20' });
    expect(rs.json().version).toBe(2); // reschedule in place — no duplicate row
    expect((await pool.query('select count(*)::int n from public.scheduled_sessions where owner_id = $1', [a.id])).rows[0].n).toBe(4);

    // rescheduled without a new date is rejected; skip leaves the row terminal
    expect((await patch(a, m2.id, 1, { status: 'rescheduled' })).statusCode).toBe(422);
    const sk = await patch(a, m2.id, 1, { status: 'skipped' });
    expect(sk.statusCode).toBe(200);
    expect(sk.json().data.status).toBe('skipped');
    expect((await patch(a, m2.id, 2, { status: 'rescheduled', local_date: '2026-03-22' })).statusCode).toBe(409); // non-planned entries are terminal
    expect((await del(a, m1.id, 2)).statusCode).toBe(409); // delete is planned-only
  });

  it('completes only via a real linked workout and is then immutable', async () => {
    const a = await makeUser();
    const e = (await schedule(a, idem(), { local_date: '2026-03-05' })).json().data;

    expect((await patch(a, e.id, 1, { status: 'completed' })).statusCode).toBe(422); // link required
    expect((await patch(a, e.id, 1, { status: 'completed', workout_session_id: randomUUID() })).statusCode).toBe(422); // unknown workout

    const w = await completedWorkout(a, '2026-03-05T18:00:00Z');
    const done = await patch(a, e.id, 1, { status: 'completed', workout_session_id: w.id });
    expect(done.statusCode).toBe(200);
    expect(done.json().data).toMatchObject({ status: 'completed', workout_session_id: w.id });

    expect((await patch(a, e.id, 2, { title: 'nope' })).statusCode).toBe(409); // immutable
    expect((await patch(a, e.id, 2, { status: 'skipped' })).statusCode).toBe(409);
    expect((await del(a, e.id, 2)).statusCode).toBe(409);
    const cal = (await calendar(a, '2026-03')).json().data;
    expect(cal.scheduled.find((x: { id: string }) => x.id === e.id).workout_session_id).toBe(w.id);
    expect(cal.workouts.map((x: { id: string }) => x.id)).toContain(w.id);
  });

  it('planned entries never inflate the streak; only the real workout counts', async () => {
    const a = await makeUser();
    const before = (await streak(a)).json().data;
    expect(before.streakWeeks).toBe(0);
    for (let i = 0; i < 4; i++) await schedule(a, idem(), { local_date: today(), title: `Planned ${i}` });
    const after = (await streak(a)).json().data;
    expect(after).toEqual(before); // scheduling changes nothing in workout_sessions

    const w = await completedWorkout(a, new Date().toISOString());
    const e = (await schedule(a, idem(), { local_date: today() })).json().data;
    await patch(a, e.id, 1, { status: 'completed', workout_session_id: w.id });
    const done = (await streak(a)).json().data;
    expect(done.streakWeeks).toBeGreaterThanOrEqual(1); // the linked real workout is what counts
  });

  it('requires If-Match, returns 404 (not 403) on foreign mutation, and replays POST idempotently', async () => {
    const [a, b] = await Promise.all([makeUser(), makeUser()]);
    const key = idem(), body = { id: randomUUID(), local_date: '2026-03-12', title: 'Repeatable', reminder_minutes_before: 30 };
    const r1 = await schedule(a, key, body);
    expect(r1.statusCode).toBe(201);
    const r2 = await schedule(a, key, body);
    expect(r2.statusCode).toBe(201);
    expect(r2.json().data.id).toBe(r1.json().data.id); // stored response replayed
    expect((await schedule(a, key, { ...body, title: 'Different' })).statusCode).toBe(422); // key reuse with a new body
    expect((await pool.query('select count(*)::int n from public.scheduled_sessions where id = $1', [body.id])).rows[0].n).toBe(1);

    const e = r1.json().data;
    expect((await app.inject({ method: 'PATCH', url: `/v1/calendar/${e.id}`, headers: h(a, idem()), payload: { title: 'x' } })).statusCode).toBe(422); // If-Match required
    expect((await patch(a, e.id, 9, { title: 'x' })).statusCode).toBe(409); // stale version
    expect((await del(a, e.id, 9)).statusCode).toBe(409);

    // RLS isolation: B sees none of A's entries and cannot mutate them — 404, no existence leak
    expect((await calendar(b, '2026-03')).json().data.scheduled).toHaveLength(0);
    expect((await patch(b, e.id, 1, { title: 'hijack' })).statusCode).toBe(404);
    expect((await del(b, e.id, 1)).statusCode).toBe(404);

    const ren = await patch(a, e.id, 1, { title: 'Renamed', reminder_minutes_before: null });
    expect(ren.statusCode).toBe(200);
    expect(ren.json().data).toMatchObject({ title: 'Renamed', reminder_minutes_before: null, status: 'planned' });
    const rm = await del(a, e.id, 2);
    expect(rm.statusCode).toBe(200);
    expect((await calendar(a, '2026-03')).json().data.scheduled.map((x: { id: string }) => x.id)).not.toContain(e.id);
  });

  it('verifies plan_id belongs to the caller and validates payloads strictly', async () => {
    const [a, b] = await Promise.all([makeUser(), makeUser()]);
    const plan = (await app.inject({ method: 'POST', url: '/v1/plans', headers: h(a, idem()), payload: { id: randomUUID(), name: 'Base', days: [{ id: randomUUID(), name: 'Day 1', exercises: [] }] } })).json().data;
    const ok = await schedule(a, idem(), { plan_id: plan.id });
    expect(ok.statusCode).toBe(201);
    expect(ok.json().data.plan_id).toBe(plan.id);

    expect((await schedule(b, idem(), { plan_id: plan.id })).statusCode).toBe(422); // A's plan is invisible to B
    expect((await schedule(a, idem(), { plan_id: randomUUID() })).statusCode).toBe(422);
    expect((await schedule(a, idem(), { owner_id: b.id })).statusCode).toBe(422); // no client-supplied owner
    expect((await schedule(a, idem(), { reminder_minutes_before: -5 })).statusCode).toBe(422);
    expect((await calendar(a, '2026-3')).statusCode).toBe(422); // month must be YYYY-MM
    expect((await calendar(a, '2026-03')).statusCode).toBe(200);
  });
});
