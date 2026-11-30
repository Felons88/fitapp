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
  const email = `i${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool, a: Awaited<ReturnType<typeof makeUser>>;
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });
const ex = randomUUID();
const day = (offset: number) => new Date(Date.now() - offset * 86400e3).toISOString();

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
  a = await makeUser();
  await pool.query("insert into public.exercises (id, slug, name, pattern, difficulty, status) values ($1,$2,'Sq','squat','beginner','published')", [ex, `s-${ex}`]);
  await pool.query("insert into public.exercise_muscles (exercise_id, muscle, role) values ($1,'quads','primary'),($1,'glutes','secondary')", [ex]);
});
afterAll(async () => { await app.close(); await pool.end(); });

describe('streak (F42)', () => {
  it('counts two completed weeks and reports the streak with a valid tz only', async () => {
    for (const off of [1, 3, 8, 10]) {
      const w = randomUUID();
      await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(a, idem()), payload: { id: w, title: 'd', started_at: day(off) } });
      await app.inject({ method: 'POST', url: `/v1/workouts/${w}/sets`, headers: h(a, idem()), payload: { id: randomUUID(), exercise_id: ex, set_index: 0, reps: 12, weight: 60, unit: 'kg', rpe: 7, source: 'manual', performed_at: day(off) } });
    }
    const s = (await app.inject({ method: 'GET', url: '/v1/streak?tz=UTC&target=2', headers: h(a) })).json().data;
    expect(s.streakWeeks).toBeGreaterThanOrEqual(2);
    expect(s.weeks[1].completedDays).toBe(2);
    expect((await app.inject({ method: 'GET', url: '/v1/streak?tz=Mars/Olympus', headers: h(a) })).statusCode).toBe(422);
  });
});

describe('progression suggestion (F17)', () => {
  it('suggests a bounded increase after two top-of-range sessions with effort', async () => {
    // sets above already exist: 2 sessions x 1 set at repMax... add second set per session for real signal
    for (const off of [1, 8]) {
      const w = randomUUID();
      await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(a, idem()), payload: { id: w, title: 'x', started_at: day(off) } });
      await app.inject({ method: 'POST', url: `/v1/workouts/${w}/sets`, headers: h(a, idem()), payload: { id: randomUUID(), exercise_id: ex, set_index: 0, reps: 12, weight: 60, unit: 'kg', rpe: 7, source: 'manual', performed_at: day(off) } });
    }
    const r = (await app.inject({ method: 'POST', url: '/v1/progression/suggest', headers: h(a), payload: { exercise_id: ex, rep_min: 8, rep_max: 12 } })).json().data;
    expect(r.action).toBe('increase');
    expect(r.weightKg - 60).toBeLessThanOrEqual(5);
    expect(r.disclaimer).toMatch(/advisory/i);
  });
  it('never suggests an increase after a pain report and ignores other users data', async () => {
    const b = await makeUser();
    const mine = (await app.inject({ method: 'POST', url: '/v1/progression/suggest', headers: h(a), payload: { exercise_id: ex, rep_min: 8, rep_max: 12, pain_reported: true } })).json().data;
    expect(mine.action).toBe('hold');
    const theirs = (await app.inject({ method: 'POST', url: '/v1/progression/suggest', headers: h(b), payload: { exercise_id: ex, rep_min: 8, rep_max: 12 } })).json().data;
    expect(theirs.action).toBe('insufficient_data');
    expect((await app.inject({ method: 'POST', url: '/v1/progression/suggest', headers: h(a), payload: { exercise_id: ex, rep_min: 8, rep_max: 4 } })).statusCode).toBe(422);
  });
});

describe('muscle recovery map API (F37)', () => {
  it('returns estimated muscle status from real load', async () => {
    const r = (await app.inject({ method: 'GET', url: '/v1/recovery/map', headers: h(a) })).json().data;
    expect(r.disclaimer).toMatch(/estimated/i);
    const muscles = r.muscles as { muscle: string; status: string; basis?: string }[];
    const quads = muscles.find((m) => m.muscle === 'quads')!;
    expect(quads.status).toMatch(/fatigued|recovering/);
    expect(muscles.find((m) => m.muscle === 'biceps')!.status).toBe('recovered');
    const b = await makeUser();
    expect((await app.inject({ method: 'GET', url: '/v1/recovery/map', headers: h(b) })).json().data.muscles.every((m: { basis: string }) => m.basis === 'no recent load')).toBe(true);
  });
});

describe('analytics (F23/F24)', () => {
  it('progression returns chronological e1RM points from own sets only', async () => {
    const u = await makeUser();
    for (const [i, w] of [[9, 60], [5, 65], [2, 70]] as const) {
      const wid = randomUUID();
      await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(u, idem()), payload: { id: wid, title: 'd', started_at: day(i) } });
      await app.inject({ method: 'POST', url: `/v1/workouts/${wid}/sets`, headers: h(u, idem()), payload: { id: randomUUID(), exercise_id: ex, set_index: 0, reps: 5, weight: w, unit: 'kg', source: 'manual', performed_at: day(i) } });
    }
    const r = await app.inject({ method: 'GET', url: `/v1/analytics/progression?exercise_id=${ex}`, headers: h(u) });
    expect(r.statusCode).toBe(200);
    const pts = r.json().data.points;
    expect(pts).toHaveLength(3);
    expect(pts[2].e1rm).toBeGreaterThan(pts[0].e1rm);
    // another user's sets for the same exercise must not leak
    const other = await makeUser();
    const r2 = await app.inject({ method: 'GET', url: `/v1/analytics/progression?exercise_id=${ex}`, headers: h(other) });
    expect(r2.json().data.points).toHaveLength(0);
  });
  it('volume buckets into ISO weeks; invalid exercise_id 422', async () => {
    const u = await makeUser();
    const wid = randomUUID();
    await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(u, idem()), payload: { id: wid, title: 'd', started_at: day(2) } });
    await app.inject({ method: 'POST', url: `/v1/workouts/${wid}/sets`, headers: h(u, idem()), payload: { id: randomUUID(), exercise_id: ex, set_index: 0, reps: 10, weight: 50, unit: 'kg', source: 'manual', performed_at: day(2) } });
    const r = await app.inject({ method: 'GET', url: '/v1/analytics/volume', headers: h(u) });
    expect(r.statusCode).toBe(200);
    const weeks = r.json().data.weeks;
    expect(weeks.length).toBe(1);
    expect(weeks[0].volumeKg).toBe(500);
    expect((await app.inject({ method: 'GET', url: '/v1/analytics/progression?exercise_id=nope', headers: h(u) })).statusCode).toBe(422);
  });
});

describe('tempo analysis (F06)', () => {
  it('summarizes rep-cycle tempo from own rep_events; other users see nothing', async () => {
    const u = await makeUser();
    const w = randomUUID();
    await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(u, idem()), payload: { id: w, title: 't', started_at: new Date().toISOString() } });
    const setId = randomUUID();
    const sr = await app.inject({ method: 'POST', url: `/v1/workouts/${w}/sets`, headers: h(u, idem()), payload: { id: setId, exercise_id: ex, set_index: 0, reps: 5, weight: 60, unit: 'kg', source: 'camera', performed_at: new Date().toISOString() } });
    expect(sr.statusCode).toBe(201);
    for (const [seq, ms] of [[1, 0], [2, 2100], [3, 4200], [4, 6400], [5, 8600]] as const) {
      await pool.query('insert into public.rep_events (id, owner_id, set_id, seq, at_ms, confidence, provenance) values ($1,$2,$3,$4,$5,$6,$7)', [randomUUID(), u.id, setId, seq, ms, 0.9, 'camera']);
    }
    const t = (await app.inject({ method: 'GET', url: `/v1/analytics/tempo?exercise_id=${ex}`, headers: h(u) })).json().data;
    expect(t.medianRepMs).toBe(2150); // intervals 2100,2100,2200,2200
    expect(t.reps).toBe(5);
    expect(t.phases).toBeNull();      // no eccentric/concentric split from timestamps
    expect(t.provisional).toBe(true);
    const other = await makeUser();
    const t2 = (await app.inject({ method: 'GET', url: `/v1/analytics/tempo?exercise_id=${ex}`, headers: h(other) })).json().data;
    expect(t2.reps).toBe(0);
    expect(t2.medianRepMs).toBeNull();
    expect((await app.inject({ method: 'GET', url: '/v1/analytics/tempo?exercise_id=nope', headers: h(u) })).statusCode).toBe(422);
  });
  it('excludes low-confidence reps instead of trusting them', async () => {
    const u = await makeUser();
    const w = randomUUID();
    await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(u, idem()), payload: { id: w, title: 't', started_at: new Date().toISOString() } });
    const setId = randomUUID();
    await app.inject({ method: 'POST', url: `/v1/workouts/${w}/sets`, headers: h(u, idem()), payload: { id: setId, exercise_id: ex, set_index: 0, reps: 3, weight: 60, unit: 'kg', source: 'camera', performed_at: new Date().toISOString() } });
    await pool.query("insert into public.rep_events (id, owner_id, set_id, seq, at_ms, confidence, provenance) values ($1,$2,$3,1,0,0.9,'camera'),($4,$2,$3,2,2000,0.9,'camera'),($5,$2,$3,3,4000,0.2,'camera')", [randomUUID(), u.id, setId, randomUUID(), randomUUID()]);
    const t = (await app.inject({ method: 'GET', url: `/v1/analytics/tempo?exercise_id=${ex}`, headers: h(u) })).json().data;
    expect(t.reps).toBe(2);
    expect(t.flags.join()).toMatch(/excluded/);
    expect(t.flags.join()).toMatch(/too few/);
  });
});

describe('muscle anatomy (F14)', () => {
  it('lists muscles with exercise counts; per-muscle exercises ordered primary first', async () => {
    const u = await makeUser();
    const m = await app.inject({ method: 'GET', url: '/v1/muscles', headers: h(u) });
    expect(m.statusCode).toBe(200);
    const muscles = m.json().data.muscles;
    expect(muscles.some((x: { muscle: string }) => x.muscle === 'quads')).toBe(true);
    const e = await app.inject({ method: 'GET', url: '/v1/muscles/quads/exercises', headers: h(u) });
    expect(e.statusCode).toBe(200);
    const exs = e.json().data.exercises;
    expect(exs.length).toBeGreaterThanOrEqual(1);
    expect(exs[0].role).toBe('primary');
    expect((await app.inject({ method: 'GET', url: '/v1/muscles/BAD-NAME/exercises', headers: h(u) })).statusCode).toBe(422);
  });
});

describe('F08 rest suggest', () => {
  it('returns deterministic advice honoring goal + RPE', async () => {
    const r = await app.inject({ method: 'POST', url: '/v1/rest/suggest', headers: h(a), payload: { goal: 'strength', rpe: 9 } });
    expect(r.statusCode).toBe(200);
    const d = r.json().data;
    expect(d.source).toBe('deterministic');
    expect(d.recommendedSec).toBeGreaterThan(150);
    expect(d.rationale).toContain('RPE');
  });
  it('validates the goal enum', async () => {
    const r = await app.inject({ method: 'POST', url: '/v1/rest/suggest', headers: h(a), payload: { goal: 'beast_mode' } });
    expect(r.statusCode).toBe(422);
  });
  it('enriches is_compound from the muscle map when exercise_id is given', async () => {
    const r = await app.inject({ method: 'POST', url: '/v1/rest/suggest', headers: h(a), payload: { goal: 'strength', exercise_id: ex } });
    expect(r.statusCode).toBe(200);
    // 'Sq' has quads+glutes -> compound -> 240s base
    expect(r.json().data.recommendedSec).toBe(240);
  });
});

describe('recovery workout (F40)', () => {
  it('excludes exercises whose primary muscle is fatigued; fresh user gets picks', async () => {
    const b = await makeUser();
    const fresh = (await app.inject({ method: 'GET', url: '/v1/recovery/workout', headers: h(b) })).json().data;
    expect(fresh.disclaimer).toMatch(/estimate|advisory/i);
    expect(fresh.exercises.some((x: { id: string }) => x.id === ex)).toBe(true);

    // `a` trained quads (the exercise's primary muscle) within the last 7 days above.
    const tired = (await app.inject({ method: 'GET', url: '/v1/recovery/workout', headers: h(a) })).json().data;
    expect(tired.skippedMuscles).toContain('quads');
    expect(tired.exercises.some((x: { id: string }) => x.id === ex)).toBe(false);
  });
});

describe('wearables (F39)', () => {
  it('reports honest sandbox providers and a zero-sample sync', async () => {
    const p = (await app.inject({ method: 'GET', url: '/v1/wearables/providers', headers: h(a) })).json().data;
    expect(p.providers[0].status.adapter).toBe('sandbox');
    const s = await app.inject({ method: 'POST', url: '/v1/wearables/sync', headers: h(a, idem()), payload: {} });
    expect(s.statusCode).toBe(200);
    const d = s.json().data;
    expect(d.synced).toBe(0);
    expect(d.adapter).toBe('sandbox');
  });
});
