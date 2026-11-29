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
async function makeUser(tier = 'free') {
  const email = `v${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  const token = ((await login.json()) as { access_token: string }).access_token;
  await pool.query("insert into public.entitlements (owner_id, tier, source) values ($1, $2, 'admin_grant') on conflict (owner_id) do update set tier = $2", [user.id, tier]);
  return { id: user.id, token };
}
let app: FastifyInstance, pool: pg.Pool;

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
}, 60_000);
afterAll(async () => { await app.close(); await pool.end(); });

describe('voice session (F02) + tool validation (F09)', () => {
  it('free tier is denied; pro gets an honest sandbox session', async () => {
    const free = await makeUser();
    const r = await app.inject({ method: 'POST', url: '/v1/voice/session', headers: { authorization: `Bearer ${free.token}` } });
    expect(r.statusCode).toBe(403);
    const pro = await makeUser('pro');
    const r2 = await app.inject({ method: 'POST', url: '/v1/voice/session', headers: { authorization: `Bearer ${pro.token}` } });
    expect(r2.statusCode).toBe(200);
    const d = r2.json().data;
    expect(d.sandbox).toBe(true);
    expect(d.available).toBe(false);       // honest: no real session without credentials
    expect(d.client_token).toBeNull();
  });
  it('validates tool calls: write needs confirmation, read does not, malformed 422', async () => {
    const u = await makeUser('pro');
    const h = { authorization: `Bearer ${u.token}` };
    const w = await app.inject({ method: 'POST', url: '/v1/voice/validate-tool', headers: h, payload: { tool: 'log_set', args: { exercise_id: randomUUID(), set_index: 0, reps: 10, weight: 60, unit: 'kg' } } });
    expect(w.statusCode).toBe(200);
    expect(w.json().data).toEqual({ valid: true, requires_confirmation: true });
    const rd = await app.inject({ method: 'POST', url: '/v1/voice/validate-tool', headers: h, payload: { tool: 'explain_exercise', args: {} } });
    expect(rd.json().data.requires_confirmation).toBe(false);
    const bad = await app.inject({ method: 'POST', url: '/v1/voice/validate-tool', headers: h, payload: { tool: 'log_set', args: { reps: 'ten' } } });
    expect(bad.statusCode).toBe(422);
  });
});
