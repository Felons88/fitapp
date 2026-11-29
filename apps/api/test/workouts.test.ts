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

async function makeUser(): Promise<{ id: string; token: string }> {
  const email = `u${randomUUID()}@test.local`;
  const password = randomUUID();
  const created = await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) });
  const user = (await created.json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  const { access_token } = (await login.json()) as { access_token: string };
  return { id: user.id, token: access_token };
}

let app: FastifyInstance;
let pool: pg.Pool;
let a: { id: string; token: string };
let b: { id: string; token: string };
const exerciseId = randomUUID();

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  await pool.query("insert into public.exercises (id, slug, name, pattern, difficulty, status) values ($1,$2,'Squat','squat','beginner','published')", [exerciseId, `squat-${exerciseId}`]);
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
  [a, b] = await Promise.all([makeUser(), makeUser()]);
});
afterAll(async () => { await app.close(); await pool.end(); });

const call = (user: { token: string } | null, method: 'POST' | 'PATCH' | 'GET', url: string, body?: unknown, headers: Record<string, string> = {}) =>
  app.inject({ method, url, payload: body as object, headers: { ...(user ? { authorization: `Bearer ${user.token}` } : {}), ...headers } });
const idem = (k = randomUUID()) => ({ 'idempotency-key': k });
const wk = (id = randomUUID()) => ({ id, title: 'Push day', started_at: new Date().toISOString() });
const set = (id = randomUUID(), over = {}) => ({ id, exercise_id: exerciseId, set_index: 0, reps: 5, weight: 60, unit: 'kg', rpe: 8, source: 'manual', performed_at: new Date().toISOString(), ...over });

describe('authentication', () => {
  it('rejects missing, malformed and forged tokens with a typed problem', async () => {
    for (const user of [null, { token: 'garbage' }, { token: a.token.slice(0, -4) + 'AAAA' }]) {
      const r = await call(user, 'POST', '/v1/workouts', wk(), idem());
      expect(r.statusCode).toBe(401);
      expect(r.json()).toMatchObject({ code: 'unauthenticated', request_id: expect.any(String) });
    }
  });
  it('echoes a request id header', async () => {
    const r = await call(null, 'GET', '/healthz');
    expect(r.headers['x-request-id']).toBeTruthy();
  });
});

describe('workouts', () => {
  it('creates, then replays the same Idempotency-Key without duplicating', async () => {
    const body = wk();
    const key = idem();
    const first = await call(a, 'POST', '/v1/workouts', body, key);
    const second = await call(a, 'POST', '/v1/workouts', body, key);
    expect(first.statusCode).toBe(201);
    expect(second.statusCode).toBe(201);
    expect(second.json().data.id).toBe(first.json().data.id);
    expect(first.json().data.owner_id).toBe(a.id);
    const { rows } = await pool.query('select count(*)::int n from public.workout_sessions where id = $1', [body.id]);
    expect(rows[0].n).toBe(1);
  });
  it('rejects a reused key with a different body', async () => {
    const key = idem();
    await call(a, 'POST', '/v1/workouts', wk(), key);
    const r = await call(a, 'POST', '/v1/workouts', wk(), key);
    expect(r.statusCode).toBe(422);
    expect(r.json().code).toBe('idempotency_mismatch');
  });
  it('requires an Idempotency-Key and rejects client-supplied owner_id', async () => {
    expect((await call(a, 'POST', '/v1/workouts', wk())).statusCode).toBe(422);
    const r = await call(a, 'POST', '/v1/workouts', { ...wk(), owner_id: b.id }, idem());
    expect(r.statusCode).toBe(422);
    expect(r.json().code).toBe('validation_failed');
  });
  it('enforces If-Match optimistic concurrency and returns the current resource on conflict', async () => {
    const w = (await call(a, 'POST', '/v1/workouts', wk(), idem())).json().data;
    const ok = await call(a, 'PATCH', `/v1/workouts/${w.id}`, { title: 'Renamed' }, { ...idem(), 'if-match': '"1"' });
    expect(ok.statusCode).toBe(200);
    expect(ok.json().data).toMatchObject({ title: 'Renamed', version: 2 });
    const stale = await call(a, 'PATCH', `/v1/workouts/${w.id}`, { title: 'Again' }, { ...idem(), 'if-match': '"1"' });
    expect(stale.statusCode).toBe(409);
    expect(stale.json().current.version).toBe(2);
    expect((await call(a, 'PATCH', `/v1/workouts/${w.id}`, { title: 'x' }, idem())).statusCode).toBe(422);
  });
  it('hides other users resources (404, no metadata leak)', async () => {
    const w = (await call(a, 'POST', '/v1/workouts', wk(), idem())).json().data;
    const r = await call(b, 'PATCH', `/v1/workouts/${w.id}`, { title: 'hijack' }, { ...idem(), 'if-match': '"1"' });
    expect(r.statusCode).toBe(404);
    expect(JSON.stringify(r.json())).not.toContain(a.id);
    const s = await call(b, 'POST', `/v1/workouts/${w.id}/sets`, set(), idem());
    expect(s.statusCode).toBe(404);
  });
});

describe('sets', () => {
  it('confirms a set idempotently and rejects bad input', async () => {
    const w = (await call(a, 'POST', '/v1/workouts', wk(), idem())).json().data;
    const body = set();
    const key = idem();
    const r1 = await call(a, 'POST', `/v1/workouts/${w.id}/sets`, body, key);
    const r2 = await call(a, 'POST', `/v1/workouts/${w.id}/sets`, body, key);
    expect(r1.statusCode).toBe(201);
    expect(r2.json().data.id).toBe(r1.json().data.id);
    expect(r1.json().data).toMatchObject({ reps: 5, weight: 60, unit: 'kg' });
    const { rows } = await pool.query("select count(*)::int n from public.outbox_events where event_type='set.confirmed' and aggregate_id = $1", [body.id]);
    expect(rows[0].n).toBe(1);
    expect((await call(a, 'POST', `/v1/workouts/${w.id}/sets`, set(randomUUID(), { reps: -3, set_index: 1 }), idem())).statusCode).toBe(422);
    expect((await call(a, 'POST', `/v1/workouts/${w.id}/sets`, set(randomUUID(), { exercise_id: randomUUID(), set_index: 2 }), idem())).statusCode).toBe(422);
    expect((await call(a, 'POST', `/v1/workouts/${w.id}/sets`, set(randomUUID(), { set_index: 0 }), idem())).statusCode).toBe(409);
  });
  it('does not accept sets on a completed workout', async () => {
    const w = (await call(a, 'POST', '/v1/workouts', wk(), idem())).json().data;
    await call(a, 'PATCH', `/v1/workouts/${w.id}`, { status: 'completed' }, { ...idem(), 'if-match': '"1"' });
    const r = await call(a, 'POST', `/v1/workouts/${w.id}/sets`, set(), idem());
    expect(r.statusCode).toBe(409);
  });
  it('never leaks raw database errors', async () => {
    const r = await call(a, 'POST', '/v1/workouts/not-a-uuid/sets', set(), idem());
    expect(r.statusCode).toBe(422);
    expect(JSON.stringify(r.json())).not.toMatch(/postgres|relation|violates|constraint/i);
  });
});
