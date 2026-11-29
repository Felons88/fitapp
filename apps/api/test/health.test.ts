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
  const email = `h${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool, a: Awaited<ReturnType<typeof makeUser>>, b: typeof a;
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });
const today = () => new Date().toISOString().slice(0, 10);

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
  [a, b] = await Promise.all([makeUser(), makeUser()]);
});
afterAll(async () => { await app.close(); await pool.end(); });

describe('nutrition targets (F33)', () => {
  const input = { age: 30, sex: 'male', weightKg: 80, heightCm: 180, activity: 'moderate', goal: 'lose' };
  it('computes and persists bounded targets', async () => {
    const r = await app.inject({ method: 'POST', url: '/v1/nutrition/targets', headers: h(a, idem()), payload: input });
    expect(r.statusCode).toBe(200);
    expect(r.json().data).toMatchObject({ status: 'estimate', bmr: 1780 });
    expect(r.json().data.tdee - r.json().data.kcal).toBe(500);
    const saved = (await app.inject({ method: 'GET', url: '/v1/nutrition/targets', headers: h(a) })).json();
    expect(saved.data.kcal).toBe(r.json().data.kcal);
    expect((await app.inject({ method: 'GET', url: '/v1/nutrition/targets', headers: h(b) })).statusCode).toBe(404);
  });
  it('refuses minors without storing numbers', async () => {
    const u = await makeUser();
    const r = await app.inject({ method: 'POST', url: '/v1/nutrition/targets', headers: h(u, idem()), payload: { ...input, age: 16 } });
    expect(r.json().data.status).toBe('refer_professional');
    expect(JSON.stringify(r.json().data)).not.toContain('kcal');
    expect((await pool.query("select status, kcal from public.nutrition_targets where owner_id = $1", [u.id])).rows[0]).toMatchObject({ status: 'refer_professional', kcal: null });
  });
});

describe('food and protein (F35)', () => {
  it('logs entries idempotently and totals a local day', async () => {
    const key = idem(), e = { id: randomUUID(), local_date: today(), description: 'chicken and rice', kcal: 620, protein_g: 45 };
    expect((await app.inject({ method: 'POST', url: '/v1/nutrition/entries', headers: h(a, key), payload: e })).statusCode).toBe(201);
    await app.inject({ method: 'POST', url: '/v1/nutrition/entries', headers: h(a, key), payload: e });
    const day = (await app.inject({ method: 'GET', url: `/v1/nutrition/day?date=${today()}`, headers: h(a) })).json().data;
    expect(day.entries).toHaveLength(1);
    expect(day.totals).toEqual({ kcal: 620, protein_g: 45 });
    expect(day.target.kcal).toBeGreaterThan(0);
    expect((await app.inject({ method: 'GET', url: `/v1/nutrition/day?date=${today()}`, headers: h(b) })).json().data.entries).toHaveLength(0);
    expect((await app.inject({ method: 'POST', url: '/v1/nutrition/entries', headers: h(a, idem()), payload: { ...e, id: randomUUID(), protein_g: 999 } })).statusCode).toBe(422);
  });
});

describe('hydration (F36)', () => {
  it('quick-adds idempotently and sums the day', async () => {
    const key = idem(), e = { id: randomUUID(), local_date: today(), ml: 500 };
    await app.inject({ method: 'POST', url: '/v1/hydration/entries', headers: h(a, key), payload: e });
    await app.inject({ method: 'POST', url: '/v1/hydration/entries', headers: h(a, key), payload: e });
    const d = (await app.inject({ method: 'GET', url: `/v1/hydration/day?date=${today()}`, headers: h(a) })).json().data;
    expect(d.total_ml).toBe(500);
    expect((await app.inject({ method: 'GET', url: `/v1/hydration/day?date=${today()}`, headers: h(b) })).json().data.total_ml).toBe(0);
    expect((await app.inject({ method: 'POST', url: '/v1/hydration/entries', headers: h(a, idem()), payload: { ...e, id: randomUUID(), ml: 9000 } })).statusCode).toBe(422);
  });
});

describe('recovery check-ins (F38)', () => {
  it('stores one check-in per local day and returns a transparent readiness', async () => {
    const d = today();
    const r1 = await app.inject({ method: 'POST', url: '/v1/recovery/checkins', headers: h(a, idem()), payload: { id: randomUUID(), local_date: d, sleep_hours: 7.5, energy: 4, soreness: 2 } });
    expect(r1.statusCode).toBe(201);
    expect(r1.json().data.readiness).toMatchObject({ status: 'scored', confidence: 1, missing: [], stop_guidance: false });
    const r2 = await app.inject({ method: 'POST', url: '/v1/recovery/checkins', headers: h(a, idem()), payload: { id: randomUUID(), local_date: d, sleep_hours: 5, pain_reported: true } });
    expect(r2.json().data.readiness).toMatchObject({ status: 'scored', stop_guidance: true });
    expect(r2.json().data.readiness.explanation).toMatch(/stop or modify/i);
    expect((await pool.query('select count(*)::int n from public.recovery_checkins where owner_id = $1', [a.id])).rows[0].n).toBe(1);
    const got = (await app.inject({ method: 'GET', url: `/v1/recovery/checkins/${d}`, headers: h(a) })).json().data;
    expect(got).toMatchObject({ sleep_hours: '5.00', pain_reported: true });
    expect((await app.inject({ method: 'GET', url: `/v1/recovery/checkins/${d}`, headers: h(b) })).statusCode).toBe(404);
    expect((await app.inject({ method: 'POST', url: '/v1/recovery/checkins', headers: h(a, idem()), payload: { id: randomUUID(), local_date: 'yesterday' } })).statusCode).toBe(422);
  });
});
