// F12 e2e: routine lifecycle + training flow against the real stack —
// create routine -> list -> workout -> sets -> progress shows the volume.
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
  const email = `e2e${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool, a: Awaited<ReturnType<typeof makeUser>>;
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });
const ex = randomUUID();

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
  a = await makeUser();
  await pool.query("insert into public.exercises (id, slug, name, pattern, difficulty, status) values ($1,$2,'E2E Squat','squat','beginner','published')", [ex, `e2e-${ex}`]);
});
afterAll(async () => { await app.close(); await pool.end(); });

describe('F12 routines e2e', () => {
  it('routine -> workout -> sets -> progress', async () => {
    const rid = randomUUID();
    const create = await app.inject({ method: 'POST', url: '/v1/routines', headers: h(a, idem()), payload: {
      id: rid, name: 'E2E Legs',
      exercises: [{ id: randomUUID(), exercise_id: ex, target_sets: 3, rep_min: 8, rep_max: 12, rest_seconds: 90 }],
    } });
    expect(create.statusCode).toBe(201);

    const list = (await app.inject({ method: 'GET', url: '/v1/routines', headers: h(a) })).json().data;
    expect(list.some((r: { id: string }) => r.id === rid)).toBe(true);

    const wid = randomUUID();
    const w = await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(a, idem()), payload: { id: wid, title: 'e2e', started_at: new Date().toISOString() } });
    expect(w.statusCode).toBe(201);
    const set = await app.inject({ method: 'POST', url: `/v1/workouts/${wid}/sets`, headers: h(a, idem()), payload: {
      id: randomUUID(), exercise_id: ex, set_index: 0, reps: 10, weight: 100, unit: 'kg', rpe: 8, source: 'manual', performed_at: new Date().toISOString(),
    } });
    expect(set.statusCode).toBe(201);

    const progress = (await app.inject({ method: 'GET', url: '/v1/progress', headers: h(a) })).json().data;
    expect(progress.weekly_volume.some((w2: { volume_kg: number }) => w2.volume_kg >= 1000)).toBe(true);
    expect(progress.records.some((r: { exercise_id: string }) => r.exercise_id === ex)).toBe(true);

    const copy = await app.inject({ method: 'POST', url: `/v1/routines/${rid}/copy`, headers: h(a, idem()), payload: { id: randomUUID() } });
    expect(copy.statusCode).toBe(201);
  });
});
