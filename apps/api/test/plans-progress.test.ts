import { execSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import pg from 'pg';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import type { FastifyInstance } from 'fastify';
import { buildApp } from '../src/app.js';
import { jwksVerifier } from '../src/auth.js';
import { withUser } from '../src/db.js';

const status = JSON.parse(execSync('supabase status -o json', { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }));
const API = status.API_URL as string;
const admin = { apikey: status.SECRET_KEY as string, authorization: `Bearer ${status.SERVICE_ROLE_KEY}`, 'content-type': 'application/json' };

async function makeUser() {
  const email = `q${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}

let app: FastifyInstance, pool: pg.Pool;
let a: Awaited<ReturnType<typeof makeUser>>, b: typeof a;
const squat: string = randomUUID(), bench: string = randomUUID();
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
  [a, b] = await Promise.all([makeUser(), makeUser()]);
  await pool.query("insert into public.exercises (id, slug, name, pattern, difficulty, status) values ($1,$2,'Squat','squat','beginner','published'), ($3,$4,'Bench','push','beginner','published')", [squat, `sq-${squat}`, bench, `bn-${bench}`]);
});
afterAll(async () => { await app.close(); await pool.end(); });

const planBody = () => ({
  id: randomUUID(), name: 'Upper/Lower', goal: 'strength',
  days: [
    { id: randomUUID(), name: 'Lower', exercises: [{ id: randomUUID(), exercise_id: squat, target_sets: 4, rep_min: 5, rep_max: 8, rest_seconds: 120 }] },
    { id: randomUUID(), name: 'Upper', exercises: [{ id: randomUUID(), exercise_id: bench, target_sets: 3, rep_min: 8, rep_max: 12, rest_seconds: 90 }] },
  ],
});

describe('plans', () => {
  it('creates a nested plan atomically, lists and reads it, replays idempotently', async () => {
    const body = planBody();
    const key = idem();
    const r1 = await app.inject({ method: 'POST', url: '/v1/plans', headers: h(a, key), payload: body });
    const r2 = await app.inject({ method: 'POST', url: '/v1/plans', headers: h(a, key), payload: body });
    expect(r1.statusCode).toBe(201);
    expect(r2.json().data.id).toBe(body.id);
    const plan = r1.json().data;
    expect(plan.days.map((d: { name: string; position: number }) => [d.position, d.name])).toEqual([[0, 'Lower'], [1, 'Upper']]);
    expect(plan.days[0].exercises[0]).toMatchObject({ target_sets: 4, rest_seconds: 120 });
    expect((await app.inject({ method: 'GET', url: `/v1/plans/${body.id}`, headers: h(a) })).json().data.name).toBe('Upper/Lower');
    expect((await app.inject({ method: 'GET', url: '/v1/plans', headers: h(a) })).json().data.some((p: { id: string }) => p.id === body.id)).toBe(true);
    expect((await pool.query('select count(*)::int n from public.plans where id = $1', [body.id])).rows[0].n).toBe(1);
  });

  it('rolls back the whole plan if any part is invalid (unknown exercise)', async () => {
    const body = planBody();
    body.days[1]!.exercises[0]!.exercise_id = randomUUID();
    const r = await app.inject({ method: 'POST', url: '/v1/plans', headers: h(a, idem()), payload: body });
    expect(r.statusCode).toBe(422);
    expect((await pool.query('select count(*)::int n from public.plans where id = $1', [body.id])).rows[0].n).toBe(0);
  });

  it('validates rep ranges and rejects unknown keys', async () => {
    const bad = planBody();
    bad.days[0]!.exercises[0]!.rep_max = 2;
    expect((await app.inject({ method: 'POST', url: '/v1/plans', headers: h(a, idem()), payload: bad })).statusCode).toBe(422);
    expect((await app.inject({ method: 'POST', url: '/v1/plans', headers: h(a, idem()), payload: { ...planBody(), owner_id: b.id } })).statusCode).toBe(422);
  });

  it('isolates plans between users and enforces If-Match', async () => {
    const body = planBody();
    await app.inject({ method: 'POST', url: '/v1/plans', headers: h(a, idem()), payload: body });
    expect((await app.inject({ method: 'GET', url: `/v1/plans/${body.id}`, headers: h(b) })).statusCode).toBe(404);
    expect((await app.inject({ method: 'PATCH', url: `/v1/plans/${body.id}`, headers: h(b, { ...idem(), 'if-match': '"1"' }), payload: { name: 'x' } })).statusCode).toBe(404);
    const ok = await app.inject({ method: 'PATCH', url: `/v1/plans/${body.id}`, headers: h(a, { ...idem(), 'if-match': '"1"' }), payload: { archived: true } });
    expect(ok.json().data).toMatchObject({ archived: true, version: 2 });
    const stale = await app.inject({ method: 'PATCH', url: `/v1/plans/${body.id}`, headers: h(a, { ...idem(), 'if-match': '"1"' }), payload: { name: 'y' } });
    expect(stale.statusCode).toBe(409);
    expect((await app.inject({ method: 'GET', url: '/v1/plans', headers: h(a) })).json().data.some((p: { id: string }) => p.id === body.id)).toBe(false); // archived hidden
  });

  it('RLS blocks attaching exercises to another users plan day', async () => {
    const body = planBody();
    await app.inject({ method: 'POST', url: '/v1/plans', headers: h(a, idem()), payload: body });
    await expect(withUser(pool, b.id, (c) => c.query('insert into public.plan_exercises (id, owner_id, plan_day_id, exercise_id, position, target_sets, rep_min, rep_max) values ($1,$2,$3,$4,5,3,5,8)', [randomUUID(), b.id, body.days[0]!.id, squat]))).rejects.toMatchObject({ code: '42501' });
  });

  it('links a workout to a plan day', async () => {
    const body = planBody();
    await app.inject({ method: 'POST', url: '/v1/plans', headers: h(a, idem()), payload: body });
    const w = randomUUID();
    const r = await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(a, idem()), payload: { id: w, title: 'Lower', started_at: new Date().toISOString(), plan_day_id: body.days[0]!.id } });
    expect(r.statusCode).toBe(201);
    expect((await pool.query('select plan_day_id from public.workout_sessions where id = $1', [w])).rows[0].plan_day_id).toBe(body.days[0]!.id);
  });
});

describe('progress analytics', () => {
  it('computes volume, e1RM and records in kg from mixed units, scoped to the caller', async () => {
    const u = await makeUser();
    const w = randomUUID();
    await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(u, idem()), payload: { id: w, title: 'Mixed', started_at: new Date().toISOString() } });
    const log = (ex: string, i: number, reps: number, weight: number | null, unit: 'kg' | 'lb') =>
      app.inject({ method: 'POST', url: `/v1/workouts/${w}/sets`, headers: h(u, idem()), payload: { id: randomUUID(), exercise_id: ex, set_index: i, reps, weight, unit, source: 'manual', performed_at: new Date().toISOString() } });
    for (const r of await Promise.all([log(squat, 0, 5, 100, 'kg'), log(squat, 1, 1, 120, 'kg'), log(bench, 0, 12, 135, 'lb'), log(bench, 1, 10, null, 'kg')])) expect(r.statusCode).toBe(201);

    const { data } = (await app.inject({ method: 'GET', url: '/v1/progress', headers: h(u) })).json();
    const rec = (ex: string) => data.records.find((r: { exercise_id: string }) => r.exercise_id === ex);
    expect(rec(squat).best_weight_kg).toBe(120);
    expect(rec(squat).best_e1rm_kg).toBe(120); // 1 rep: the weight itself; 100x5 => 116.67 < 120
    expect(rec(squat).best_set_volume_kg).toBe(500);
    const lbKg = 135 * 0.45359237;
    expect(rec(bench).best_weight_kg).toBeCloseTo(lbKg, 1);
    expect(rec(bench).best_e1rm_kg).toBeCloseTo(lbKg * (1 + 12 / 30), 1);
    expect(data.records).toHaveLength(2); // bodyweight set excluded from loaded records
    const total = data.weekly_volume.reduce((s: number, x: { volume_kg: number }) => s + x.volume_kg, 0);
    expect(total).toBeCloseTo(500 + 120 + lbKg * 12, 1);
    expect(data.weekly_volume.reduce((s: number, x: { sets: number }) => s + x.sets, 0)).toBe(4);

    const empty = (await app.inject({ method: 'GET', url: '/v1/progress', headers: h(b) })).json().data;
    expect(empty.records).toEqual([]);
    expect(empty.weekly_volume).toEqual([]);
    expect((await app.inject({ method: 'GET', url: '/v1/progress' })).statusCode).toBe(401);
  });

  it('e1RM is withheld above 12 reps', async () => {
    const { rows } = await pool.query('select public.estimate_1rm(60, 13) as hi, public.estimate_1rm(60, 0) as zero, public.estimate_1rm(60, 10) as ten');
    expect(rows[0]).toEqual({ hi: null, zero: null, ten: '80.00' });
  });

  it('high-rep sets still set weight/volume records with null e1RM; zero-weight sets make no record', async () => {
    const u = await makeUser();
    const w = randomUUID();
    await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(u, idem()), payload: { id: w, title: 'Edge', started_at: new Date().toISOString() } });
    const log = (ex: string, i: number, reps: number, weight: number | null) =>
      app.inject({ method: 'POST', url: `/v1/workouts/${w}/sets`, headers: h(u, idem()), payload: { id: randomUUID(), exercise_id: ex, set_index: i, reps, weight, unit: 'kg', source: 'manual', performed_at: new Date().toISOString() } });
    expect((await log(squat, 0, 15, 60)).statusCode).toBe(201); // beyond the e1RM rep cap
    expect((await log(bench, 0, 10, 0)).statusCode).toBe(201);  // logged but unloaded
    const { data } = (await app.inject({ method: 'GET', url: '/v1/progress', headers: h(u) })).json();
    const rec = data.records.find((r: { exercise_id: string }) => r.exercise_id === squat);
    expect(rec.best_weight_kg).toBe(60);
    expect(rec.best_set_volume_kg).toBe(900);
    expect(rec.best_e1rm_kg).toBeNull();
    expect(data.records.some((r: { exercise_id: string }) => r.exercise_id === bench)).toBe(false);
  });
});
