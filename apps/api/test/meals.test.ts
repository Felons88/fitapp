import { execSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import pg from 'pg';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import type { FastifyInstance } from 'fastify';
import { buildApp } from '../src/app.js';
import { jwksVerifier } from '../src/auth.js';
import type { FoodLookupProvider, FoodPhotoProvider } from '@repsense/providers';

const status = JSON.parse(execSync('supabase status -o json', { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }));
const API = status.API_URL as string;
const admin = { apikey: status.SECRET_KEY as string, authorization: `Bearer ${status.SERVICE_ROLE_KEY}`, 'content-type': 'application/json' };
async function makeUser() {
  const email = `m${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool;
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });

const fakeLookup: FoodLookupProvider = {
  status: () => ({ adapter: 'live', provider: 'openfoodfacts', note: 'test' }),
  barcode: async (code) => code === '3017620422003'
    ? { barcode: code, name: 'Nutella', brand: 'Ferrero', per100g: { kcal: 539, proteinG: 6.3, carbsG: 57.5, fatG: 30.9 }, source: 'openfoodfacts' }
    : null,
  search: async (q) => q === 'oats' ? [{ name: 'Rolled oats', per100g: { kcal: 379, proteinG: 13, carbsG: 68, fatG: 7 }, source: 'openfoodfacts' }] : [],
};
const fakePhoto: FoodPhotoProvider = {
  status: () => ({ adapter: 'sandbox', provider: 'vision-ai', note: 'test' }),
  analyze: async () => ({ items: [], estimateOnly: true, sandbox: true }),
};

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }), providers: { foodLookup: fakeLookup, foodPhoto: fakePhoto } });
  await app.ready();
}, 60_000);
afterAll(async () => { await app.close(); await pool.end(); });

const CANDIDATES = [
  { id: 'b1', name: 'Oats', mealSlot: 'breakfast', calories: 450, proteinG: 18, carbsG: 60, fatG: 12, priceCents: 300 },
  { id: 'l1', name: 'Chicken bowl', mealSlot: 'lunch', calories: 600, proteinG: 45, carbsG: 55, fatG: 18 },
  { id: 'd1', name: 'Salmon', mealSlot: 'dinner', calories: 620, proteinG: 40, carbsG: 60, fatG: 24, allergens: ['fish'] },
  { id: 's1', name: 'Yogurt', mealSlot: 'snack', calories: 200, proteinG: 15, carbsG: 20, fatG: 6 },
];

describe('meal planning (F34) + food lookup (F31/F32)', () => {
  it('composes a plan from supplied candidates and saved targets', async () => {
    const u = await makeUser();
    const r = await app.inject({ method: 'POST', url: '/v1/meals/plan', headers: h(u), payload: { targets: { calories: 2000, proteinG: 120, carbsG: 200, fatG: 65 }, candidates: CANDIDATES } });
    expect(r.statusCode).toBe(200);
    const d = r.json().data;
    expect(d.plan.meals).toHaveLength(4);
    expect(d.disclaimer).toContain('allergen');
  });
  it('excludes allergen candidates', async () => {
    const u = await makeUser();
    const r = await app.inject({ method: 'POST', url: '/v1/meals/plan', headers: h(u), payload: { targets: { calories: 2000, proteinG: 120, carbsG: 200, fatG: 65 }, candidates: CANDIDATES, prefs: { allergens: ['fish'] } } });
    expect(r.statusCode).toBe(200);
    const ids = r.json().data.plan.meals.map((m: { meal: { id: string } }) => m.meal.id);
    expect(ids).not.toContain('d1');
  });
  it('honors required_tags and a tighter tolerance honestly', async () => {
    const u = await makeUser();
    const tagged = CANDIDATES.map((c) => ({ ...c, tags: [c.id === 's1' ? 'vegetarian' : 'meat'] }));
    const r = await app.inject({ method: 'POST', url: '/v1/meals/plan', headers: h(u), payload: { targets: { calories: 2000, proteinG: 120, carbsG: 200, fatG: 65 }, candidates: tagged, prefs: { required_tags: ['vegetarian'] } } });
    expect(r.statusCode).toBe(200);
    const meals = r.json().data.plan.meals;
    expect(meals).toHaveLength(1);
    expect(meals[0].meal.id).toBe('s1');
    // totals 1870 vs 2000 target: within default 15% but outside a 1% tolerance
    const tight = await app.inject({ method: 'POST', url: '/v1/meals/plan', headers: h(u), payload: { targets: { calories: 2000, proteinG: 120, carbsG: 200, fatG: 65 }, candidates: CANDIDATES, tolerance: 0.01 } });
    expect(tight.json().data.plan.within_targets).toBe(false);
    expect((await app.inject({ method: 'POST', url: '/v1/meals/plan', headers: h(u), payload: { targets: { calories: 2000, proteinG: 120, carbsG: 200, fatG: 65 }, candidates: CANDIDATES, tolerance: 2 } })).statusCode).toBe(422);
  });
  it('409 without targets and none saved; 422 on bad candidates', async () => {
    const u = await makeUser();
    const r = await app.inject({ method: 'POST', url: '/v1/meals/plan', headers: h(u), payload: { candidates: CANDIDATES } });
    expect(r.statusCode).toBe(409);
    const bad = await app.inject({ method: 'POST', url: '/v1/meals/plan', headers: h(u), payload: { targets: { calories: 2000, proteinG: 1, carbsG: 1, fatG: 1 }, candidates: [] } });
    expect(bad.statusCode).toBe(422);
  });
  it('barcode lookup returns attributed product; unknown → 404', async () => {
    const u = await makeUser();
    const hit = await app.inject({ method: 'GET', url: '/v1/foods/barcode/3017620422003', headers: h(u) });
    expect(hit.statusCode).toBe(200);
    expect(hit.json().data.item.name).toBe('Nutella');
    expect((await app.inject({ method: 'GET', url: '/v1/foods/barcode/0000', headers: h(u) })).statusCode).toBe(404);
    expect((await app.inject({ method: 'GET', url: '/v1/foods/barcode/abc', headers: h(u) })).statusCode).toBe(422);
  });
  it('food search + honest sandbox photo estimate', async () => {
    const u = await makeUser();
    const s = await app.inject({ method: 'GET', url: '/v1/foods/search?q=oats', headers: h(u) });
    expect(s.statusCode).toBe(200);
    expect(s.json().data.items[0].name).toBe('Rolled oats');
    const p = await app.inject({ method: 'POST', url: '/v1/foods/photo-estimate', headers: h(u), payload: { image_ref: 'x' } });
    expect(p.statusCode).toBe(200);
    expect(p.json().data.sandbox).toBe(true);
  });
});

describe('persisted meal plans (F34)', () => {
  const PLAN_BODY = {
    local_date: '2026-02-01',
    source: 'generated',
    targets: { calories: 2000, proteinG: 120, carbsG: 200, fatG: 65 },
    items: [
      { position: 0, name: 'Oats', kcal: 450, protein_g: 18, carbs_g: 60, fat_g: 12 },
      { position: 1, name: 'Chicken bowl', kcal: 600, protein_g: 45, carbs_g: 55, fat_g: 18 },
    ],
  };

  it('create → list → get → delete with If-Match; other user isolated', async () => {
    const u = await makeUser(), other = await makeUser();
    const planId = randomUUID();
    const c = await app.inject({ method: 'POST', url: '/v1/meals/plans', headers: h(u, idem()), payload: { ...PLAN_BODY, id: planId } });
    expect(c.statusCode).toBe(201);
    const plan = c.json().data;
    expect(plan.items).toHaveLength(2);
    // omitted item ids get server uuids
    expect(plan.items.every((i: { id: string }) => /^[0-9a-f-]{36}$/i.test(i.id))).toBe(true);
    expect(Number(plan.items[0].kcal)).toBe(450);

    const list = await app.inject({ method: 'GET', url: '/v1/meals/plans?from=2026-01-01&to=2026-03-01', headers: h(u) });
    expect(list.statusCode).toBe(200);
    expect(list.json().data.plans).toHaveLength(1);
    expect(list.json().data.plans[0].items).toHaveLength(2);
    // outside the range → empty
    expect((await app.inject({ method: 'GET', url: '/v1/meals/plans?from=2026-03-02&to=2026-03-31', headers: h(u) })).json().data.plans).toHaveLength(0);

    const g = await app.inject({ method: 'GET', url: `/v1/meals/plans/${planId}`, headers: h(u) });
    expect(g.statusCode).toBe(200);
    expect(g.json().data.items[1].name).toBe('Chicken bowl');

    // other user: 404 everywhere — no existence leak
    expect((await app.inject({ method: 'GET', url: `/v1/meals/plans/${planId}`, headers: h(other) })).statusCode).toBe(404);
    expect((await app.inject({ method: 'GET', url: '/v1/meals/plans?from=2026-01-01&to=2026-03-01', headers: h(other) })).json().data.plans).toHaveLength(0);
    expect((await app.inject({ method: 'DELETE', url: `/v1/meals/plans/${planId}`, headers: h(other, { ...idem(), 'if-match': '"1"' }) })).statusCode).toBe(404);

    // delete: missing If-Match → 422, stale version → 409, correct → 200
    expect((await app.inject({ method: 'DELETE', url: `/v1/meals/plans/${planId}`, headers: h(u, idem()) })).statusCode).toBe(422);
    expect((await app.inject({ method: 'DELETE', url: `/v1/meals/plans/${planId}`, headers: h(u, { ...idem(), 'if-match': '"99"' }) })).statusCode).toBe(409);
    const del = await app.inject({ method: 'DELETE', url: `/v1/meals/plans/${planId}`, headers: h(u, { ...idem(), 'if-match': `"${c.json().version}"` }) });
    expect(del.statusCode).toBe(200);
    expect((await app.inject({ method: 'GET', url: `/v1/meals/plans/${planId}`, headers: h(u) })).statusCode).toBe(404);
  });

  it('idempotent re-POST replays without duplicating rows; strict body 422', async () => {
    const u = await makeUser();
    const key = idem();
    const payload = { id: randomUUID(), local_date: '2026-02-02', items: [{ position: 0, name: 'Yogurt', kcal: 200 }] };
    const p1 = await app.inject({ method: 'POST', url: '/v1/meals/plans', headers: h(u, key), payload });
    const p2 = await app.inject({ method: 'POST', url: '/v1/meals/plans', headers: h(u, key), payload });
    expect(p1.statusCode).toBe(201);
    expect(p2.statusCode).toBe(201);
    expect(p2.json().data.id).toBe(p1.json().data.id);
    const list = await app.inject({ method: 'GET', url: '/v1/meals/plans?from=2026-02-02&to=2026-02-02', headers: h(u) });
    expect(list.json().data.plans).toHaveLength(1);
    expect(list.json().data.plans[0].items).toHaveLength(1);

    const bad = await app.inject({ method: 'POST', url: '/v1/meals/plans', headers: h(u, idem()), payload: { id: randomUUID(), local_date: '2026-02-02', items: [{ position: 0, name: 'x' }], bogus: 1 } });
    expect(bad.statusCode).toBe(422);
    expect((await app.inject({ method: 'POST', url: '/v1/meals/plans', headers: h(u, idem()), payload: { id: randomUUID(), local_date: '2026-02-02', items: [] } })).statusCode).toBe(422);
    expect((await app.inject({ method: 'POST', url: '/v1/meals/plans', headers: h(u), payload })).statusCode).toBe(422);
  });
});
