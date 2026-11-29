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
  const email = `j${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool;
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
}, 60_000);
afterAll(async () => { await app.close(); await pool.end(); });

describe('journal (F45)', () => {
  it('create → list → edit with If-Match → delete; RLS isolated', async () => {
    const u = await makeUser(), other = await makeUser();
    const id = randomUUID();
    const c = await app.inject({ method: 'POST', url: '/v1/journal', headers: h(u, idem()), payload: { id, local_date: '2026-01-10', body: 'Felt strong today', entry_kind: 'written' } });
    expect(c.statusCode).toBe(201);
    expect(c.json().data.ai_summary).toBeNull();

    const list = await app.inject({ method: 'GET', url: '/v1/journal', headers: h(u) });
    expect(list.json().data.entries).toHaveLength(1);
    // other user cannot see or touch it (404, not 403 — no existence leak)
    expect((await app.inject({ method: 'GET', url: `/v1/journal/${id}`, headers: h(other) })).statusCode).toBe(404);
    expect((await app.inject({ method: 'PATCH', url: `/v1/journal/${id}`, headers: h(other, { ...idem(), 'if-match': '"1"' }), payload: { body: 'x' } })).statusCode).toBe(404);

    const v = c.json().version;
    const bad = await app.inject({ method: 'PATCH', url: `/v1/journal/${id}`, headers: h(u, { ...idem(), 'if-match': '"99"' }), payload: { body: 'edited' } });
    expect(bad.statusCode).toBe(409);
    const ok = await app.inject({ method: 'PATCH', url: `/v1/journal/${id}`, headers: h(u, { ...idem(), 'if-match': `"${v}"` }), payload: { body: 'edited' } });
    expect(ok.statusCode).toBe(200);
    expect(ok.json().data.body).toBe('edited');

    const del = await app.inject({ method: 'DELETE', url: `/v1/journal/${id}`, headers: h(u, { ...idem(), 'if-match': `"${ok.json().version}"` }) });
    expect(del.statusCode).toBe(200);
    expect((await app.inject({ method: 'GET', url: `/v1/journal/${id}`, headers: h(u) })).statusCode).toBe(404);
  });
  it('idempotent re-POST replays; invalid body 422; missing If-Match 422', async () => {
    const u = await makeUser();
    const id = randomUUID(), key = idem();
    const p1 = await app.inject({ method: 'POST', url: '/v1/journal', headers: h(u, key), payload: { id, local_date: '2026-01-11', body: 'note', entry_kind: 'dictated' } });
    const p2 = await app.inject({ method: 'POST', url: '/v1/journal', headers: h(u, key), payload: { id, local_date: '2026-01-11', body: 'note', entry_kind: 'dictated' } });
    expect(p2.statusCode).toBe(201);
    expect(p2.json().data.id).toBe(p1.json().data.id);
    expect((await app.inject({ method: 'POST', url: '/v1/journal', headers: h(u, idem()), payload: { id: randomUUID(), local_date: '2026-01-11', body: '' } })).statusCode).toBe(422);
    expect((await app.inject({ method: 'PATCH', url: `/v1/journal/${id}`, headers: h(u, idem()), payload: { body: 'x' } })).statusCode).toBe(422);
  });
});
