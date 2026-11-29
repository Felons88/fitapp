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
  const email = `b${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool;
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });
const today = () => new Date().toISOString().slice(0, 10);

const measure = (u: { token: string }, body: Record<string, unknown>, key = idem()) =>
  app.inject({ method: 'POST', url: '/v1/measurements', headers: h(u, key), payload: body });
const photoKey = (uid: string) => `photos/${uid}/${randomUUID()}`;
const intent = (u: { token: string }, body: Record<string, unknown>, key = idem()) =>
  app.inject({ method: 'POST', url: '/v1/photos/upload-intent', headers: h(u, key), payload: body });
const complete = (u: { token: string }, id: string, storage_key: string) =>
  app.inject({ method: 'POST', url: `/v1/photos/${id}/complete`, headers: h(u, idem()), payload: { storage_key } });

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
});
afterAll(async () => { await app.close(); await pool.end(); });

describe('body measurements (F27)', () => {
  it('creates with server-derived units, replays idempotently, serves history and latest', async () => {
    const a = await makeUser();
    const key = idem();
    const body = { id: randomUUID(), measured_on: today(), kind: 'weight', value: 82.4, notes: 'morning' };
    const r1 = await measure(a, body, key);
    expect(r1.statusCode).toBe(201);
    expect(r1.json().data).toMatchObject({ owner_id: a.id, kind: 'weight', value: 82.4, unit: 'kg', notes: 'morning' }); // default metric
    const r2 = await measure(a, body, key);
    expect(r2.statusCode).toBe(201);
    expect(r2.json().data.id).toBe(r1.json().data.id);
    expect((await pool.query('select count(*)::int n from public.body_measurements where owner_id = $1', [a.id])).rows[0].n).toBe(1);

    await measure(a, { id: randomUUID(), measured_on: '2026-11-01', kind: 'weight', value: 81.0 });
    await measure(a, { id: randomUUID(), measured_on: '2026-11-20', kind: 'waist', value: 88 });

    const all = (await app.inject({ method: 'GET', url: '/v1/measurements', headers: h(a) })).json().data;
    expect(all).toHaveLength(3);
    const weights = (await app.inject({ method: 'GET', url: '/v1/measurements?kind=weight', headers: h(a) })).json().data;
    expect(weights).toHaveLength(2);
    expect(weights.map((w: { value: number }) => w.value)).toEqual([82.4, 81.0]); // measured_on desc
    const ranged = (await app.inject({ method: 'GET', url: '/v1/measurements?from=2026-11-01&to=2026-11-15', headers: h(a) })).json().data;
    expect(ranged).toHaveLength(1);
    expect(ranged[0].kind).toBe('weight');

    const latest = (await app.inject({ method: 'GET', url: '/v1/measurements/latest', headers: h(a) })).json().data;
    expect(latest).toHaveLength(2); // one per kind
    expect(latest.find((m: { kind: string }) => m.kind === 'weight').value).toBe(82.4); // newest weight, not the Nov 1 one
    expect(latest.find((m: { kind: string }) => m.kind === 'waist').value).toBe(88);
  });

  it('patch honors If-Match and validates plausibility; delete removes the row', async () => {
    const a = await makeUser();
    const m = (await measure(a, { id: randomUUID(), measured_on: today(), kind: 'waist', value: 90 })).json().data;

    const stale = await app.inject({ method: 'PATCH', url: `/v1/measurements/${m.id}`, headers: h(a, { ...idem(), 'if-match': '"9"' }), payload: { value: 89 } });
    expect(stale.statusCode).toBe(409);
    expect(stale.json().current.version).toBe(1);
    const bad = await app.inject({ method: 'PATCH', url: `/v1/measurements/${m.id}`, headers: h(a, { ...idem(), 'if-match': '"1"' }), payload: { value: 999 } });
    expect(bad.statusCode).toBe(422); // implausible waist
    const ok = await app.inject({ method: 'PATCH', url: `/v1/measurements/${m.id}`, headers: h(a, { ...idem(), 'if-match': '"1"' }), payload: { value: 89.5, notes: null } });
    expect(ok.statusCode).toBe(200);
    expect(ok.json().data).toMatchObject({ value: 89.5, notes: null });
    expect(ok.json().version).toBe(2);

    const del = await app.inject({ method: 'DELETE', url: `/v1/measurements/${m.id}`, headers: h(a, idem()) });
    expect(del.statusCode).toBe(200);
    expect((await app.inject({ method: 'GET', url: '/v1/measurements', headers: h(a) })).json().data).toHaveLength(0);
    expect((await app.inject({ method: 'DELETE', url: `/v1/measurements/${m.id}`, headers: h(a, idem()) })).statusCode).toBe(404);
  });

  it('rejects implausible values and enforces owner isolation', async () => {
    const [a, b] = await Promise.all([makeUser(), makeUser()]);
    expect((await measure(a, { id: randomUUID(), measured_on: today(), kind: 'weight', value: 5 })).statusCode).toBe(422);
    expect((await measure(a, { id: randomUUID(), measured_on: today(), kind: 'bodyfat_pct', value: 99 })).statusCode).toBe(422);
    expect((await measure(a, { id: randomUUID(), measured_on: today(), kind: 'waist', value: 999 })).statusCode).toBe(422);
    expect((await measure(a, { id: randomUUID(), measured_on: today(), kind: 'bmi', value: 22 })).statusCode).toBe(422); // unknown kind
    expect((await measure(a, { id: randomUUID(), measured_on: today(), kind: 'weight', value: 80, owner_id: b.id })).statusCode).toBe(422); // no client-supplied owner

    const m = (await measure(a, { id: randomUUID(), measured_on: today(), kind: 'weight', value: 80 })).json().data;
    expect((await app.inject({ method: 'GET', url: '/v1/measurements', headers: h(b) })).json().data).toHaveLength(0);
    expect((await app.inject({ method: 'GET', url: '/v1/measurements/latest', headers: h(b) })).json().data).toHaveLength(0);
    expect((await app.inject({ method: 'PATCH', url: `/v1/measurements/${m.id}`, headers: h(b, { ...idem(), 'if-match': '"1"' }), payload: { value: 1 } })).statusCode).toBe(404);
    expect((await app.inject({ method: 'DELETE', url: `/v1/measurements/${m.id}`, headers: h(b, idem()) })).statusCode).toBe(404);
    expect((await app.inject({ method: 'GET', url: '/v1/measurements?kind=grams', headers: h(a) })).statusCode).toBe(422);
  });

  it('derives imperial units from the owner profile', async () => {
    const a = await makeUser();
    await pool.query("insert into public.profiles (owner_id, unit_system) values ($1,'imperial')", [a.id]);
    const w = (await measure(a, { id: randomUUID(), measured_on: today(), kind: 'weight', value: 180 })).json().data;
    expect(w.unit).toBe('lb');
    const waist = (await measure(a, { id: randomUUID(), measured_on: today(), kind: 'waist', value: 34 })).json().data;
    expect(waist.unit).toBe('in');
    const bf = (await measure(a, { id: randomUUID(), measured_on: today(), kind: 'bodyfat_pct', value: 18 })).json().data;
    expect(bf.unit).toBe('pct');
    expect((await measure(a, { id: randomUUID(), measured_on: today(), kind: 'weight', value: 900 })).statusCode).toBe(422); // > 880 lb bound
  });
});

describe('progress photos (F25)', () => {
  it('upload-intent is honestly labeled sandbox; replay is idempotent', async () => {
    const a = await makeUser();
    const key = idem();
    const body = { id: randomUUID(), taken_on: today(), width: 1200, height: 1600, caption: 'front' };
    const r1 = await intent(a, body, key);
    expect(r1.statusCode).toBe(201);
    expect(r1.json().data).toMatchObject({ photo_id: body.id, upload_url: null, status: 'sandbox', provider: 'supabase-storage' }); // labeled adapter, no fabricated URL
    const r2 = await intent(a, body, key);
    expect(r2.statusCode).toBe(201);
    expect(r2.json().data.photo_id).toBe(body.id);
    expect((await pool.query('select count(*)::int n from public.progress_photos where owner_id = $1', [a.id])).rows[0].n).toBe(1);
    const row = (await pool.query('select status, is_sandbox, storage_key from public.progress_photos where id = $1', [body.id])).rows[0];
    expect(row).toMatchObject({ status: 'pending_upload', is_sandbox: true, storage_key: null });
  });

  it('complete accepts only caller-scoped keys and stamps is_sandbox', async () => {
    const [a, b] = await Promise.all([makeUser(), makeUser()]);
    const p = (await intent(a, { id: randomUUID(), taken_on: today() })).json().data;

    expect((await complete(a, p.photo_id, `photos/${b.id}/${randomUUID()}`)).statusCode).toBe(422); // foreign prefix rejected
    expect((await complete(a, p.photo_id, `photos/${a.id}/not-a-uuid`)).statusCode).toBe(422);
    expect((await complete(a, p.photo_id, `other/${a.id}/${randomUUID()}`)).statusCode).toBe(422);

    const done = await complete(a, p.photo_id, photoKey(a.id));
    expect(done.statusCode).toBe(200);
    expect(done.json().data).toMatchObject({ status: 'uploaded', is_sandbox: true, url: null });
    expect((await complete(a, p.photo_id, photoKey(a.id))).statusCode).toBe(409); // already completed
    expect((await complete(b, p.photo_id, photoKey(b.id))).statusCode).toBe(404); // invisible under RLS
  });

  it('list/get are owner-only, caption patch honors If-Match, delete removes', async () => {
    const [a, b] = await Promise.all([makeUser(), makeUser()]);
    const p = (await intent(a, { id: randomUUID(), taken_on: today(), caption: 'day one' })).json().data;

    expect((await app.inject({ method: 'GET', url: '/v1/photos', headers: h(b) })).json().data).toHaveLength(0);
    expect((await app.inject({ method: 'GET', url: `/v1/photos/${p.photo_id}`, headers: h(b) })).statusCode).toBe(404);

    const one = await app.inject({ method: 'GET', url: `/v1/photos/${p.photo_id}`, headers: h(a) });
    expect(one.statusCode).toBe(200);
    expect(one.json().data).toMatchObject({ id: p.photo_id, status: 'pending_upload', visibility: 'private', url: null, caption: 'day one' });
    const list = (await app.inject({ method: 'GET', url: '/v1/photos', headers: h(a) })).json().data;
    expect(list).toHaveLength(1);
    expect(list[0].url).toBeNull(); // no fabricated signed URL in sandbox

    expect((await app.inject({ method: 'PATCH', url: `/v1/photos/${p.photo_id}`, headers: h(a, { ...idem(), 'if-match': '"7"' }), payload: { caption: 'x' } })).statusCode).toBe(409);
    expect((await app.inject({ method: 'PATCH', url: `/v1/photos/${p.photo_id}`, headers: h(a, { ...idem(), 'if-match': '"1"' }), payload: { caption: 'y'.repeat(201) } })).statusCode).toBe(422);
    const patched = await app.inject({ method: 'PATCH', url: `/v1/photos/${p.photo_id}`, headers: h(a, { ...idem(), 'if-match': '"1"' }), payload: { caption: 'week 1' } });
    expect(patched.statusCode).toBe(200);
    expect(patched.json().data.caption).toBe('week 1');
    expect(patched.json().version).toBe(2);
    expect((await app.inject({ method: 'PATCH', url: `/v1/photos/${p.photo_id}`, headers: h(b, { ...idem(), 'if-match': '"2"' }), payload: { caption: 'hijack' } })).statusCode).toBe(404);

    expect((await app.inject({ method: 'DELETE', url: `/v1/photos/${p.photo_id}`, headers: h(a, idem()) })).statusCode).toBe(200);
    expect((await app.inject({ method: 'GET', url: `/v1/photos/${p.photo_id}`, headers: h(a) })).statusCode).toBe(404);
  });

  it('compare returns exactly the two requested photos and hides foreign ids', async () => {
    const [a, b] = await Promise.all([makeUser(), makeUser()]);
    const p1 = (await intent(a, { id: randomUUID(), taken_on: '2026-11-01' })).json().data;
    const p2 = (await intent(a, { id: randomUUID(), taken_on: '2026-11-20' })).json().data;
    await complete(a, p1.photo_id, photoKey(a.id));
    await complete(a, p2.photo_id, photoKey(a.id));
    const foreign = (await intent(b, { id: randomUUID(), taken_on: today() })).json().data;

    const cmp = await app.inject({ method: 'GET', url: `/v1/photos/compare?a=${p1.photo_id}&b=${p2.photo_id}`, headers: h(a) });
    expect(cmp.statusCode).toBe(200);
    expect(Object.keys(cmp.json().data).sort()).toEqual(['a', 'b']);
    expect(cmp.json().data.a.id).toBe(p1.photo_id);
    expect(cmp.json().data.b.id).toBe(p2.photo_id);

    expect((await app.inject({ method: 'GET', url: `/v1/photos/compare?a=${p1.photo_id}&b=${foreign.photo_id}`, headers: h(a) })).statusCode).toBe(404); // b is foreign — no leak
    expect((await app.inject({ method: 'GET', url: `/v1/photos/compare?a=${p1.photo_id}&b=${randomUUID()}`, headers: h(a) })).statusCode).toBe(404);
    expect((await app.inject({ method: 'GET', url: '/v1/photos/compare?a=not-uuid&b=x', headers: h(a) })).statusCode).toBe(422);
    expect((await app.inject({ method: 'GET', url: `/v1/photos/${p1.photo_id}/compare?a=${p1.photo_id}&b=${p2.photo_id}`, headers: h(a) })).statusCode).toBe(404); // compare is a collection route, not per-photo
  });
});
