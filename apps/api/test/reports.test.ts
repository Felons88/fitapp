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
  const email = `r${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool;
const exerciseId = randomUUID();
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });

/** UTC Monday of the last fully completed ISO week, mirroring the worker. */
const lastWeekStart = (now = new Date()) => {
  const d = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  d.setUTCDate(d.getUTCDate() - ((d.getUTCDay() + 6) % 7) - 7);
  return d.toISOString().slice(0, 10);
};
const lastWeek = lastWeekStart();
const inLastWeek = `${lastWeek}T10:00:00.000Z`;

async function logWorkoutLastWeek(u: { token: string }, reps = 5, weight = 60) {
  const w = (await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(u, idem()), payload: { id: randomUUID(), title: 'Last week', started_at: inLastWeek } })).json().data;
  await app.inject({ method: 'POST', url: `/v1/workouts/${w.id}/sets`, headers: h(u, idem()), payload: { id: randomUUID(), exercise_id: exerciseId, set_index: 0, reps, weight, unit: 'kg', source: 'manual', performed_at: inLastWeek } });
  await app.inject({ method: 'PATCH', url: `/v1/workouts/${w.id}`, headers: h(u, { ...idem(), 'if-match': '"1"' }), payload: { status: 'completed', ended_at: `${lastWeek}T11:00:00.000Z` } });
  return w;
}
const generate = (u: { token: string }, body: object = {}) => app.inject({ method: 'POST', url: '/v1/reports/weekly/generate', headers: h(u, idem()), payload: body });
const list = (u: { token: string }) => app.inject({ method: 'GET', url: '/v1/reports/weekly', headers: h(u) });
const one = (u: { token: string }, wk: string) => app.inject({ method: 'GET', url: `/v1/reports/weekly/${wk}`, headers: h(u) });

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  await pool.query("insert into public.exercises (id, slug, name, pattern, difficulty, status) values ($1,$2,'Squat','squat','beginner','published')", [exerciseId, `squat-${exerciseId}`]);
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
});
afterAll(async () => { await app.close(); await pool.end(); });

describe('weekly reports (F29)', () => {
  it('generate produces a deterministic metrics-only report from real logged workouts', async () => {
    const a = await makeUser();
    await logWorkoutLastWeek(a, 5, 60); // 5 reps x 60kg = 300 kg volume
    await logWorkoutLastWeek(a, 8, 50); // second session: 8 x 50 = 400 kg

    const r = await generate(a);
    expect(r.statusCode).toBe(200);
    const rep = r.json().data;
    expect(rep).toMatchObject({
      week_start: lastWeek,
      owner_id: a.id,
      source: 'deterministic',
      narrative: null, // metrics-only honesty: no fabricated AI text
    });
    expect(rep.metrics).toMatchObject({ workouts: 2, sets: 2, reps: 13, volume_kg: 700, streak_weeks: 1, pr_count: 1 });
    expect(rep.metrics.top_exercises[0]).toMatchObject({ exercise_id: exerciseId, name: 'Squat', sets: 2 });

    // persisted and re-readable via both read routes; any day in the week resolves it
    const l = (await list(a)).json().data;
    expect(l).toHaveLength(1);
    expect(l[0].id).toBe(rep.id);
    expect((await one(a, lastWeek)).json().data.id).toBe(rep.id);
    const midWeek = new Date(`${lastWeek}T00:00:00Z`);
    midWeek.setUTCDate(midWeek.getUTCDate() + 3);
    expect((await one(a, midWeek.toISOString().slice(0, 10))).json().data.id).toBe(rep.id);

    // the notification hook event was emitted
    const ev = (await pool.query("select count(*)::int n from public.outbox_events where event_type = 'report.weekly_ready' and payload->>'owner_id' = $1", [a.id])).rows[0].n;
    expect(ev).toBeGreaterThanOrEqual(1);
  });

  it('re-generate is idempotent: same week, same metrics, single row', async () => {
    const a = await makeUser();
    await logWorkoutLastWeek(a, 5, 60);
    const r1 = await generate(a);
    const r2 = await generate(a); // different idempotency key -> real re-run
    expect(r2.statusCode).toBe(200);
    expect(r2.json().data.week_start).toBe(lastWeek);
    expect(r2.json().data.metrics.volume_kg).toBe(300);
    const n = (await pool.query('select count(*)::int n from public.weekly_reports where owner_id = $1 and week_start = $2', [a.id, lastWeek])).rows[0].n;
    expect(n).toBe(1); // upsert, not a duplicate row
  });

  it('owner isolation and 404 for a week with no report', async () => {
    const [a, b] = await Promise.all([makeUser(), makeUser()]);
    await logWorkoutLastWeek(a);
    await generate(a);

    expect((await one(b, lastWeek)).statusCode).toBe(404); // B has no report for that week
    expect((await list(b)).json().data).toHaveLength(0);
    const bGen = await generate(b); // B generates own (zero-activity) report
    expect(bGen.statusCode).toBe(200);
    expect(bGen.json().data.metrics.workouts).toBe(0);
    expect(bGen.json().data.owner_id).toBe(b.id);
    const bList = (await list(b)).json().data;
    expect(bList).toHaveLength(1);
    expect(bList[0].owner_id).toBe(b.id); // RLS: only own rows visible

    expect((await one(a, '2020-01-06')).statusCode).toBe(404); // a Monday long before signup
    expect((await one(a, 'not-a-date')).statusCode).toBe(422);
  });

  it('rejects generation for an incomplete week and bad input', async () => {
    const a = await makeUser();
    const d = new Date(Date.UTC(new Date().getUTCFullYear(), new Date().getUTCMonth(), new Date().getUTCDate()));
    d.setUTCDate(d.getUTCDate() - ((d.getUTCDay() + 6) % 7)); // current week Monday
    expect((await generate(a, { week_start: d.toISOString().slice(0, 10) })).statusCode).toBe(422);
    expect((await generate(a, { week_start: '2026-01-06' })).statusCode).toBe(422); // 2026-01-06 is a Tuesday
    expect((await generate(a, { week_start: 'bogus' })).statusCode).toBe(422);
    expect((await generate(a, { owner_id: randomUUID() })).statusCode).toBe(422); // no client-supplied owner
    expect((await app.inject({ method: 'GET', url: '/v1/reports/weekly', headers: {} })).statusCode).toBe(401);
  });
});
