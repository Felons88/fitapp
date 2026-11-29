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
  const email = `x${randomUUID()}@test.local`, password = randomUUID();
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

describe('video review (F28)', () => {
  it('request is honestly queued with sandbox upload; consent required', async () => {
    const u = await makeUser();
    const noConsent = await app.inject({ method: 'POST', url: '/v1/videos/review', headers: h(u, idem()), payload: { id: randomUUID() } });
    expect(noConsent.statusCode).toBe(422); // consent_media literal(true) required
    const r = await app.inject({ method: 'POST', url: '/v1/videos/review', headers: h(u, idem()), payload: { id: randomUUID(), duration_seconds: 30, consent_media: true } });
    expect(r.statusCode).toBe(201);
    const d = r.json().data;
    expect(d.review.status).toBe('queued');
    expect(d.upload_url).toBeNull();
    expect(d.review.observations).toEqual([]);
    expect(d.review.analysis_source).toBe('none');
  });
  it('cancel works once with If-Match; completed/cancelled rejects re-cancel', async () => {
    const u = await makeUser();
    const c = (await app.inject({ method: 'POST', url: '/v1/videos/review', headers: h(u, idem()), payload: { id: randomUUID(), consent_media: true } })).json();
    const id = c.data.review.id, v = c.version;
    const ok = await app.inject({ method: 'POST', url: `/v1/videos/review/${id}/cancel`, headers: h(u, { ...idem(), 'if-match': `"${v}"` }), payload: {} });
    expect(ok.statusCode).toBe(200);
    expect(ok.json().data.status).toBe('cancelled');
    const again = await app.inject({ method: 'POST', url: `/v1/videos/review/${id}/cancel`, headers: h(u, { ...idem(), 'if-match': `"${ok.json().version}"` }), payload: {} });
    expect(again.statusCode).toBe(409);
  });
  it('bad exercise 422, foreign review 404, RLS-isolated list', async () => {
    const u = await makeUser(), other = await makeUser();
    const bad = await app.inject({ method: 'POST', url: '/v1/videos/review', headers: h(u, idem()), payload: { id: randomUUID(), exercise_id: randomUUID(), consent_media: true } });
    expect(bad.statusCode).toBe(422);
    const c = (await app.inject({ method: 'POST', url: '/v1/videos/review', headers: h(u, idem()), payload: { id: randomUUID(), consent_media: true } })).json();
    expect((await app.inject({ method: 'GET', url: `/v1/videos/review/${c.data.review.id}`, headers: h(other) })).statusCode).toBe(404);
    expect((await app.inject({ method: 'GET', url: '/v1/videos/reviews', headers: h(other) })).json().data.reviews).toHaveLength(0);
  });
});
