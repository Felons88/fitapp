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
  const email = `e${randomUUID()}@test.local`, password = randomUUID();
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

describe('equipment scan (F15)', () => {
  it('catalog readable; sandbox scan reports no fabricated detections', async () => {
    const u = await makeUser();
    const cat = await app.inject({ method: 'GET', url: '/v1/equipment', headers: h(u) });
    expect(cat.statusCode).toBe(200);
    expect(cat.json().data.equipment.length).toBeGreaterThanOrEqual(10);

    const s = await app.inject({ method: 'POST', url: '/v1/equipment/scan', headers: h(u, idem()), payload: { id: randomUUID(), image_ref: 'photos/x' } });
    expect(s.statusCode).toBe(201);
    const d = s.json().data;
    expect(d.scan.candidates).toEqual([]);
    expect(d.scan.classifier_source).toBe('sandbox');
    expect(d.classifier.adapter).toBe('sandbox');
    expect(d.scan.status).toBe('unconfirmed');
  });
  it('confirm requires If-Match, validates catalog id, resolves once', async () => {
    const u = await makeUser();
    const eq = (await app.inject({ method: 'GET', url: '/v1/equipment', headers: h(u) })).json().data.equipment[0];
    const s = (await app.inject({ method: 'POST', url: '/v1/equipment/scan', headers: h(u, idem()), payload: { id: randomUUID(), image_ref: 'p' } })).json();
    const scanId = s.data.scan.id, v = s.version;

    expect((await app.inject({ method: 'POST', url: `/v1/equipment/scans/${scanId}/confirm`, headers: h(u, idem()), payload: { equipment_id: eq.id, confirmed: true } })).statusCode).toBe(422);
    const ok = await app.inject({ method: 'POST', url: `/v1/equipment/scans/${scanId}/confirm`, headers: h(u, { ...idem(), 'if-match': `"${v}"` }), payload: { equipment_id: eq.id, confirmed: true } });
    expect(ok.statusCode).toBe(200);
    expect(ok.json().data.status).toBe('confirmed');
    expect(ok.json().data.confirmed_equipment_id).toBe(eq.id);
    // second confirm → already resolved 409
    const again = await app.inject({ method: 'POST', url: `/v1/equipment/scans/${scanId}/confirm`, headers: h(u, { ...idem(), 'if-match': `"${ok.json().version}"` }), payload: { equipment_id: eq.id, confirmed: true } });
    expect(again.statusCode).toBe(409);
    // unknown equipment id 422 on a fresh scan
    const s2 = (await app.inject({ method: 'POST', url: '/v1/equipment/scan', headers: h(u, idem()), payload: { id: randomUUID(), image_ref: 'p' } })).json();
    const badEq = await app.inject({ method: 'POST', url: `/v1/equipment/scans/${s2.data.scan.id}/confirm`, headers: h(u, { ...idem(), 'if-match': `"${s2.version}"` }), payload: { equipment_id: randomUUID(), confirmed: true } });
    expect(badEq.statusCode).toBe(422);
  });
  it('scans are RLS-isolated (404 not 403 for foreign scan)', async () => {
    const u = await makeUser(), other = await makeUser();
    const s = (await app.inject({ method: 'POST', url: '/v1/equipment/scan', headers: h(u, idem()), payload: { id: randomUUID(), image_ref: 'p' } })).json();
    const r = await app.inject({ method: 'POST', url: `/v1/equipment/scans/${s.data.scan.id}/confirm`, headers: h(other, { ...idem(), 'if-match': '"1"' }), payload: { equipment_id: randomUUID(), confirmed: true } });
    expect(r.statusCode).toBe(404);
    expect((await app.inject({ method: 'GET', url: '/v1/equipment/scans', headers: h(other) })).json().data.scans).toHaveLength(0);
  });
});
