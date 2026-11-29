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
  const email = `a${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool, a: Awaited<ReturnType<typeof makeUser>>;
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });
const day = (offset: number) => new Date(Date.now() - offset * 86400e3).toISOString().slice(0, 10);

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
  a = await makeUser();
});
afterAll(async () => { await app.close(); await pool.end(); });

describe('F30 assessments', () => {
  it('serves the protocol catalog', async () => {
    const r = await app.inject({ method: 'GET', url: '/v1/assessments/protocols', headers: h(a) });
    expect(r.statusCode).toBe(200);
    expect(r.json().data.protocols.map((p: { code: string }) => p.code)).toContain('pushup_max');
  });
  it('records a valid result and lists it', async () => {
    const r = await app.inject({ method: 'POST', url: '/v1/assessments', headers: h(a, idem()), payload: { id: randomUUID(), protocol: 'pushup_max', value: 42, local_date: day(0) } });
    if (r.statusCode !== 201) throw new Error('POST=' + r.statusCode + ' ' + r.body);
    const lr = await app.inject({ method: 'GET', url: '/v1/assessments?protocol=pushup_max', headers: h(a) });
    if (!lr.json().data) throw new Error('GET=' + lr.statusCode + ' ' + lr.body);
    const list = lr.json().data.results;
    expect(list.some((x: { value: number }) => x.value === 42)).toBe(true);
  });
  it('rejects out-of-range values and unknown protocols', async () => {
    const bad = await app.inject({ method: 'POST', url: '/v1/assessments', headers: h(a, idem()), payload: { id: randomUUID(), protocol: 'pushup_max', value: 9999, local_date: day(0) } });
    expect(bad.statusCode).toBe(422);
    const unk = await app.inject({ method: 'POST', url: '/v1/assessments', headers: h(a, idem()), payload: { id: randomUUID(), protocol: 'one_arm_fly', value: 5, local_date: day(0) } });
    expect(unk.statusCode).toBe(422);
  });
  it('compares same-protocol results and flags fatigue caveat', async () => {
    await app.inject({ method: 'POST', url: '/v1/assessments', headers: h(a, idem()), payload: { id: randomUUID(), protocol: 'plank_hold', value: 60, local_date: day(10), conditions: { fatigued: true } } });
    await app.inject({ method: 'POST', url: '/v1/assessments', headers: h(a, idem()), payload: { id: randomUUID(), protocol: 'plank_hold', value: 90, local_date: day(0) } });
    const c = (await app.inject({ method: 'GET', url: '/v1/assessments/plank_hold/compare', headers: h(a) })).json().data;
    expect(c.status).toBe('compared');
    expect(c.delta).toBe(30);
    expect(c.improved).toBe(true);
    expect(c.caveat).toContain('fatigued');
    const none = await app.inject({ method: 'GET', url: '/v1/assessments/sit_reach/compare', headers: h(a) });
    expect(none.statusCode).toBe(404);
  });
  it('deletes only the owner row', async () => {
    const id = randomUUID();
    await app.inject({ method: 'POST', url: '/v1/assessments', headers: h(a, idem()), payload: { id, protocol: 'sit_reach', value: 12, local_date: day(0) } });
    const d = await app.inject({ method: 'DELETE', url: `/v1/assessments/${id}`, headers: h(a, idem()) });
    expect(d.statusCode).toBe(200);
    const again = await app.inject({ method: 'DELETE', url: `/v1/assessments/${id}`, headers: h(a, idem()) });
    expect(again.statusCode).toBe(404);
  });
});
