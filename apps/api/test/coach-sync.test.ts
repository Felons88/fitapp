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
  const email = `cs${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool, a: Awaited<ReturnType<typeof makeUser>>;
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
  a = await makeUser();
});
afterAll(async () => { await app.close(); await pool.end(); });

describe('coach sessions (F01)', () => {
  it('stores a session with events; list returns it verbatim', async () => {
    const sid = randomUUID();
    const r = await app.inject({ method: 'POST', url: '/v1/coach/sessions', headers: h(a, idem()), payload: {
      id: sid, exercise_name: 'Squat', started_at: new Date().toISOString(), ended_at: new Date().toISOString(),
      reps_counted: 8, cues: [{ type: 'depth', at: 1.2 }], summary: { consistency: 0.9 },
      events: [{ id: randomUUID(), kind: 'rep', payload: { n: 1 }, at: new Date().toISOString() }],
    } });
    expect(r.statusCode).toBe(201);
    const list = (await app.inject({ method: 'GET', url: '/v1/coach/sessions', headers: h(a) })).json().data;
    const mine = list.sessions.find((s: { id: string }) => s.id === sid);
    expect(mine.reps_counted).toBe(8);
    expect(mine.summary.consistency).toBe(0.9);
    expect((await pool.query('select count(*)::int c from public.pose_events where session_id=$1', [sid])).rows[0].c).toBe(1);
  });
  it('rejects a bad event kind with 422', async () => {
    const r = await app.inject({ method: 'POST', url: '/v1/coach/sessions', headers: h(a, idem()), payload: {
      id: randomUUID(), exercise_name: 'x', started_at: new Date().toISOString(),
      events: [{ id: randomUUID(), kind: 'bogus', at: new Date().toISOString() }],
    } });
    expect(r.statusCode).toBe(422);
  });
});

describe('sync operations (F20)', () => {
  it('records an op; identical replay returns the stored response', async () => {
    const key = idem();
    const payload = { id: randomUUID(), kind: 'workout_set.create', payload: { set: 1 } };
    const one = await app.inject({ method: 'POST', url: '/v1/sync/operations', headers: h(a, key), payload });
    expect(one.statusCode).toBe(201);
    expect(one.json().data.operation.status).toBe('applied');
    expect(one.json().data.deduplicated).toBe(false);
    const two = await app.inject({ method: 'POST', url: '/v1/sync/operations', headers: h(a, key), payload });
    expect(two.statusCode).toBe(201);
    expect(two.json().data.operation.id).toBe(payload.id);
    const list = (await app.inject({ method: 'GET', url: '/v1/sync/operations', headers: h(a) })).json().data;
    expect(list.operations.length).toBeGreaterThanOrEqual(1);
  });
});
