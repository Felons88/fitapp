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
let app: FastifyInstance, pool: pg.Pool, a: Awaited<ReturnType<typeof makeUser>>, b: typeof a;
const h = (u: { token: string }) => ({ authorization: `Bearer ${u.token}` });

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
  [a, b] = await Promise.all([makeUser(), makeUser()]);
  await pool.query('insert into public.user_achievements (owner_id, code) values ($1,$2)', [a.id, 'first_workout']);
});
afterAll(async () => { await app.close(); await pool.end(); });

describe('achievements read API (F41)', () => {
  it('lists catalog + own unlocks, never another user\'s', async () => {
    const mine = (await app.inject({ method: 'GET', url: '/v1/achievements', headers: h(a) })).json().data;
    expect(mine.available.map((x: { code: string }) => x.code)).toContain('three_week_streak');
    expect(mine.earned).toEqual([expect.objectContaining({ code: 'first_workout' })]);
    const other = (await app.inject({ method: 'GET', url: '/v1/achievements', headers: h(b) })).json().data;
    expect(other.earned).toEqual([]);
    expect((await app.inject({ method: 'GET', url: '/v1/achievements' })).statusCode).toBe(401);
  });
});
