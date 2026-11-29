import { execSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import pg from 'pg';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import type { FastifyInstance } from 'fastify';
import { DEFAULT_MONTHLY_LIMITS } from '@repsense/contracts';
import { buildApp } from '../src/app.js';
import { jwksVerifier, type Verifier } from '../src/auth.js';
import { withUser } from '../src/db.js';

const status = JSON.parse(execSync('supabase status -o json', { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }));
const API = status.API_URL as string;
const admin = { apikey: status.SECRET_KEY as string, authorization: `Bearer ${status.SERVICE_ROLE_KEY}`, 'content-type': 'application/json' };

async function makeUser() {
  const email = `p${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}

let app: FastifyInstance, staleApp: FastifyInstance, pool: pg.Pool;
let a: Awaited<ReturnType<typeof makeUser>>, b: typeof a;
const verify = jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' });
const tag = randomUUID().slice(0, 8);

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, verify, logLevel: 'silent' });
  const stale: Verifier = async (t) => ({ ...(await verify(t)), iat: Math.floor(Date.now() / 1000) - 3600 });
  staleApp = buildApp({ pool, verify: stale, logLevel: 'silent' });
  await Promise.all([app.ready(), staleApp.ready()]);
  [a, b] = await Promise.all([makeUser(), makeUser()]);
  const pub = randomUUID(), draft = randomUUID();
  await pool.query("insert into public.exercises (id, slug, name, pattern, equipment, difficulty, status) values ($1,$2,$3,'squat','{barbell}','beginner','published'), ($4,$5,$6,'squat','{barbell}','beginner','draft')", [pub, `pub-${tag}`, `Pub ${tag}`, draft, `dr-${tag}`, `Draft ${tag}`]);
  await pool.query("insert into public.exercise_muscles values ($1,'quads','primary'), ($1,'glutes','secondary')", [pub]);
});
afterAll(async () => { await Promise.all([app.close(), staleApp.close()]); await pool.end(); });

const h = (u: { token: string }, extra: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...extra });
const idem = () => ({ 'idempotency-key': randomUUID() });

describe('catalog', () => {
  it('returns only published exercises with muscles, and filters', async () => {
    const r = await app.inject({ method: 'GET', url: `/v1/exercises?q=${tag}`, headers: h(a) });
    expect(r.statusCode).toBe(200);
    const d = r.json().data;
    expect(d).toHaveLength(1);
    expect(d[0].muscles).toEqual(expect.arrayContaining([{ muscle: 'quads', role: 'primary' }]));
    expect(d[0].camera_tracking_status).toBe('unsupported');
    expect((await app.inject({ method: 'GET', url: '/v1/exercises?equipment=kettlebell&q=' + tag, headers: h(a) })).json().data).toHaveLength(0);
    expect((await app.inject({ method: 'GET', url: '/v1/exercises?limit=9999', headers: h(a) })).statusCode).toBe(422);
    expect((await app.inject({ method: 'GET', url: '/v1/exercises' })).statusCode).toBe(401);
  });
});

describe('consent and privacy', () => {
  it('records consent history, reports latest state, and queues revocation events', async () => {
    const post = (granted: boolean) => app.inject({ method: 'POST', url: '/v1/privacy/consents', headers: h(a, idem()), payload: { purpose: 'voice_cloud', granted, policy_version: '2026-11' } });
    expect((await post(true)).statusCode).toBe(201);
    await new Promise((r) => setTimeout(r, 15));
    expect((await post(false)).statusCode).toBe(201);
    const cur = (await app.inject({ method: 'GET', url: '/v1/privacy/consents', headers: h(a) })).json().data;
    expect(cur).toEqual([expect.objectContaining({ purpose: 'voice_cloud', granted: false })]);
    expect((await pool.query("select count(*)::int n from public.outbox_events where event_type='consent.revoked' and payload->>'owner_id' = $1", [a.id])).rows[0].n).toBe(1);
    expect((await app.inject({ method: 'GET', url: '/v1/privacy/consents', headers: h(b) })).json().data).toEqual([]);
    expect((await app.inject({ method: 'POST', url: '/v1/privacy/consents', headers: h(a, idem()), payload: { purpose: 'nope', granted: true, policy_version: 'v' } })).statusCode).toBe(422);
  });

  it('exports only the callers own data, uncached', async () => {
    const w = randomUUID();
    await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(b, idem()), payload: { id: w, title: 'B private', started_at: new Date().toISOString() } });
    const mine = await app.inject({ method: 'GET', url: '/v1/privacy/export', headers: h(b) });
    expect(mine.headers['cache-control']).toBe('no-store');
    expect(JSON.stringify(mine.json().data.workouts)).toContain('B private');
    expect(JSON.stringify((await app.inject({ method: 'GET', url: '/v1/privacy/export', headers: h(a) })).json())).not.toContain('B private');
    expect((await app.inject({ method: 'GET', url: `/v1/workouts/${w}`, headers: h(a) })).statusCode).toBe(404);
    expect((await app.inject({ method: 'GET', url: `/v1/workouts/${w}`, headers: h(b) })).json().data.title).toBe('B private');
  });

  it('requires explicit confirmation and recent sign-in for deletion, then queues a tombstone', async () => {
    const u = await makeUser();
    const url = '/v1/privacy/deletions';
    expect((await app.inject({ method: 'POST', url, headers: h(u, idem()), payload: {} })).statusCode).toBe(422);
    expect((await staleApp.inject({ method: 'POST', url, headers: h(u, idem()), payload: { confirm: 'DELETE' } })).statusCode).toBe(401);
    const ok = await app.inject({ method: 'POST', url, headers: h(u, idem()), payload: { confirm: 'DELETE' } });
    expect(ok.statusCode).toBe(202);
    expect(ok.json().data.status).toBe('tombstoned');
    const q = await pool.query("select count(*)::int n from public.outbox_events where event_type='privacy.deletion_requested' and payload->>'owner_id' = $1", [u.id]);
    expect(q.rows[0].n).toBe(1);
  });
});

describe('entitlements and metering', () => {
  it('database tier limits equal the contract defaults (single source of truth)', async () => {
    const { rows } = await pool.query('select tier, meter, monthly_limit from public.tier_limits');
    expect(rows).toHaveLength(15);
    for (const r of rows) expect(r.monthly_limit).toBe((DEFAULT_MONTHLY_LIMITS as any)[r.tier][r.meter]);
  });

  it('defaults to free, and reflects a server-granted tier and expiry', async () => {
    const u = await makeUser();
    expect((await app.inject({ method: 'GET', url: '/v1/me/entitlement', headers: h(u) })).json().data).toMatchObject({ tier: 'free', source: 'default', limits: { voice_seconds: 0, coach_text_turns: 20 } });
    await pool.query("insert into public.entitlements (owner_id, tier, source) values ($1,'pro','sandbox')", [u.id]);
    expect((await app.inject({ method: 'GET', url: '/v1/me/entitlement', headers: h(u) })).json().data).toMatchObject({ tier: 'pro', source: 'sandbox', limits: { voice_seconds: 7200 } });
    await pool.query("update public.entitlements set expires_at = now() - interval '1 day' where owner_id = $1", [u.id]);
    expect((await app.inject({ method: 'GET', url: '/v1/me/entitlement', headers: h(u) })).json().data.tier).toBe('free');
  });

  it('concurrent reservations can never exceed the limit', async () => {
    const u = await makeUser();
    const res = await Promise.allSettled(Array.from({ length: 40 }, () => withUser(pool, u.id, (c) => c.query("select public.reserve_usage('coach_text_turns', 1)"))));
    expect(res.filter((r) => r.status === 'fulfilled')).toHaveLength(20);
    const rejected = res.filter((r): r is PromiseRejectedResult => r.status === 'rejected');
    expect(rejected).toHaveLength(20);
    expect(rejected.every((r) => (r.reason as { code: string }).code === '53400')).toBe(true);
    const { rows } = await pool.query("select reserved, used from public.usage_ledger where owner_id = $1 and meter = 'coach_text_turns'", [u.id]);
    expect(rows[0]).toEqual({ reserved: 20, used: 0 });
  });

  it('settles reservations with actual usage and frees unused quota', async () => {
    const u = await makeUser();
    await withUser(pool, u.id, (c) => c.query("select public.reserve_usage('coach_text_turns', 5)"));
    await withUser(pool, u.id, (c) => c.query("select public.settle_usage('coach_text_turns', 5, 2)"));
    const v = (await app.inject({ method: 'GET', url: '/v1/me/entitlement', headers: h(u) })).json().data;
    expect(v.used.coach_text_turns).toBe(2);
    await expect(withUser(pool, u.id, (c) => c.query("select public.reserve_usage('voice_seconds', 1)"))).rejects.toMatchObject({ code: '53400' }); // free tier has no voice
    await expect(withUser(pool, u.id, (c) => c.query("select public.reserve_usage('bogus', 1)"))).rejects.toMatchObject({ code: '22023' });
  });

  it('clients cannot write the ledger directly', async () => {
    await expect(withUser(pool, a.id, (c) => c.query("insert into public.usage_ledger (owner_id, meter, period) values ($1,'coach_text_turns','2026-11')", [a.id]))).rejects.toMatchObject({ code: '42501' });
  });
});
