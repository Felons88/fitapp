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
  const email = `t${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool;
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });

// catalog fixtures (written as superuser; RLS hides the draft from clients)
const exSquat = randomUUID();      // published, has substitution rules
const exGoblet = randomUUID();     // published, equipment substitute of squat
const exPushup = randomUUID();     // published, injury substitute of squat
const exOther = randomUUID();      // published, no rules
const exDraft = randomUUID();      // draft -> invisible to clients

const ex = (id: string, sets = 3) => ({ id: randomUUID(), exercise_id: id, target_sets: sets, rep_min: 6, rep_max: 10, rest_seconds: 90 });
const createRoutine = (u: { token: string }, key = idem(), body?: object) =>
  app.inject({ method: 'POST', url: '/v1/routines', headers: h(u, key), payload: body ?? { id: randomUUID(), name: 'Leg day', exercises: [ex(exSquat), ex(exGoblet)] } });
const createPlan = async (u: { token: string }, exerciseId = exSquat) => {
  const dayId = randomUUID(), entryId = randomUUID();
  const r = await app.inject({
    method: 'POST', url: '/v1/plans', headers: h(u, idem()),
    payload: { id: randomUUID(), name: 'Program', days: [{ id: dayId, name: 'Day 1', exercises: [{ id: entryId, exercise_id: exerciseId, target_sets: 3, rep_min: 6, rep_max: 10, rest_seconds: 90 }] }] },
  });
  expect(r.statusCode).toBe(201);
  return { plan: r.json().data, entryId };
};

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  await pool.query(
    `insert into public.exercises (id, slug, name, pattern, difficulty, status) values
       ($1,$2,'Barbell Squat','squat','intermediate','published'),
       ($3,$4,'Goblet Squat','squat','beginner','published'),
       ($5,$6,'Push-Up','push','beginner','published'),
       ($7,$8,'Leg Press','squat','beginner','published'),
       ($9,$10,'Secret Draft','squat','beginner','draft')`,
    [exSquat, `sq-${exSquat}`, exGoblet, `gs-${exGoblet}`, exPushup, `pu-${exPushup}`, exOther, `lp-${exOther}`, exDraft, `dr-${exDraft}`],
  );
  await pool.query(
    `insert into public.exercise_substitutions (from_exercise_id, to_exercise_id, reason_code, note, provisional) values
       ($1,$2,'equipment','No barbell or rack needed',true),
       ($1,$3,'injury','Lower load pressing alternative',true)`,
    [exSquat, exGoblet, exPushup],
  );
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
});
afterAll(async () => { await app.close(); await pool.end(); });

describe('routines (F14)', () => {
  it('create -> list -> get -> patch -> delete; replay is idempotent; stale version is 409', async () => {
    const u = await makeUser();
    const key = idem(), body = { id: randomUUID(), name: 'Leg day', exercises: [ex(exSquat), ex(exGoblet)] };
    const r1 = await app.inject({ method: 'POST', url: '/v1/routines', headers: h(u, key), payload: body });
    expect(r1.statusCode).toBe(201);
    expect(r1.json().data).toMatchObject({ id: body.id, name: 'Leg day', archived: false, version: 1 });
    expect(r1.json().data.exercises.map((e: { exercise_id: string }) => e.exercise_id)).toEqual([exSquat, exGoblet]);
    expect(r1.json().data.exercises[1].position).toBe(1);

    const r2 = await app.inject({ method: 'POST', url: '/v1/routines', headers: h(u, key), payload: body });
    expect(r2.statusCode).toBe(201);
    expect(r2.json().data.id).toBe(r1.json().data.id);
    expect((await pool.query('select count(*)::int n from public.routines where owner_id = $1', [u.id])).rows[0].n).toBe(1);

    const list = (await app.inject({ method: 'GET', url: '/v1/routines', headers: h(u) })).json().data;
    expect(list).toHaveLength(1);
    expect(list[0].id).toBe(body.id);

    const got = await app.inject({ method: 'GET', url: `/v1/routines/${body.id}`, headers: h(u) });
    expect(got.statusCode).toBe(200);
    expect(got.json().version).toBe(1);

    // patch: rename + reorder the list (positions follow array order)
    const patch = await app.inject({
      method: 'PATCH', url: `/v1/routines/${body.id}`, headers: h(u, { ...idem(), 'if-match': '"1"' }),
      payload: { name: 'Leg day v2', exercises: [ex(exGoblet), ex(exSquat)] },
    });
    expect(patch.statusCode).toBe(200);
    expect(patch.json().data.name).toBe('Leg day v2');
    expect(patch.json().version).toBe(2);
    expect(patch.json().data.exercises.map((e: { exercise_id: string }) => e.exercise_id)).toEqual([exGoblet, exSquat]);

    const stale = await app.inject({ method: 'PATCH', url: `/v1/routines/${body.id}`, headers: h(u, { ...idem(), 'if-match': '"1"' }), payload: { name: 'nope' } });
    expect(stale.statusCode).toBe(409);
    expect(stale.json().current.version).toBe(2);

    const delStale = await app.inject({ method: 'DELETE', url: `/v1/routines/${body.id}`, headers: h(u, { ...idem(), 'if-match': '"1"' }) });
    expect(delStale.statusCode).toBe(409);
    const del = await app.inject({ method: 'DELETE', url: `/v1/routines/${body.id}`, headers: h(u, { ...idem(), 'if-match': '"2"' }) });
    expect(del.statusCode).toBe(200);
    expect((await app.inject({ method: 'GET', url: `/v1/routines/${body.id}`, headers: h(u) })).statusCode).toBe(404);
    expect((await pool.query('select count(*)::int n from public.routine_exercises where routine_id = $1', [body.id])).rows[0].n).toBe(0);
  });

  it('isolates routines between owners', async () => {
    const [a, b] = await Promise.all([makeUser(), makeUser()]);
    const r = (await createRoutine(a)).json().data;
    expect((await app.inject({ method: 'GET', url: `/v1/routines/${r.id}`, headers: h(b) })).statusCode).toBe(404);
    expect((await app.inject({ method: 'GET', url: '/v1/routines', headers: h(b) })).json().data).toHaveLength(0);
    expect((await app.inject({ method: 'PATCH', url: `/v1/routines/${r.id}`, headers: h(b, { ...idem(), 'if-match': '"1"' }), payload: { name: 'hijack' } })).statusCode).toBe(404);
    expect((await app.inject({ method: 'DELETE', url: `/v1/routines/${r.id}`, headers: h(b, { ...idem(), 'if-match': '"1"' }) })).statusCode).toBe(404);
    expect((await app.inject({ method: 'POST', url: `/v1/routines/${r.id}/copy`, headers: h(b, idem()), payload: { id: randomUUID() } })).statusCode).toBe(404);
    expect((await app.inject({ method: 'GET', url: `/v1/routines/${r.id}`, headers: h(a) })).statusCode).toBe(200);
  });

  it('rejects unpublished exercise ids, bad rep ranges and client-supplied owner', async () => {
    const u = await makeUser();
    expect((await createRoutine(u, idem(), { id: randomUUID(), name: 'x', exercises: [ex(exDraft)] })).statusCode).toBe(422);
    expect((await createRoutine(u, idem(), { id: randomUUID(), name: 'x', exercises: [ex(randomUUID())] })).statusCode).toBe(422);
    expect((await createRoutine(u, idem(), { id: randomUUID(), name: 'x', exercises: [{ ...ex(exSquat), rep_min: 10, rep_max: 5 }] })).statusCode).toBe(422);
    expect((await createRoutine(u, idem(), { id: randomUUID(), name: 'x', exercises: [], owner_id: u.id })).statusCode).toBe(422);
    expect((await app.inject({ method: 'GET', url: `/v1/routines/not-a-uuid`, headers: h(u) })).statusCode).toBe(422);
    expect((await app.inject({ method: 'PATCH', url: `/v1/routines/${randomUUID()}`, headers: h(u, idem()), payload: { name: 'x' } })).statusCode).toBe(422); // missing If-Match
  });

  it('copy duplicates the exercise list under a new id', async () => {
    const u = await makeUser();
    const src = (await createRoutine(u)).json().data;
    const key = idem(), copyId = randomUUID();
    const c1 = await app.inject({ method: 'POST', url: `/v1/routines/${src.id}/copy`, headers: h(u, key), payload: { id: copyId } });
    expect(c1.statusCode).toBe(201);
    expect(c1.json().data.id).toBe(copyId);
    expect(c1.json().data.name).toBe('Leg day (copy)');
    expect(c1.json().data.exercises.map((e: { exercise_id: string }) => e.exercise_id)).toEqual([exSquat, exGoblet]);
    expect(c1.json().data.exercises[0].id).not.toBe(src.exercises[0].id);

    const c2 = await app.inject({ method: 'POST', url: `/v1/routines/${src.id}/copy`, headers: h(u, key), payload: { id: copyId } });
    expect(c2.statusCode).toBe(201);
    expect(c2.json().data.id).toBe(copyId);
    expect((await pool.query('select count(*)::int n from public.routines where owner_id = $1', [u.id])).rows[0].n).toBe(2);

    const named = await app.inject({ method: 'POST', url: `/v1/routines/${src.id}/copy`, headers: h(u, idem()), payload: { id: randomUUID(), name: 'Travel variant' } });
    expect(named.json().data.name).toBe('Travel variant');
    expect((await app.inject({ method: 'POST', url: `/v1/routines/${randomUUID()}/copy`, headers: h(u, idem()), payload: { id: randomUUID() } })).statusCode).toBe(404);
  });
});

describe('exercise substitutions (F16)', () => {
  it('lists published substitutes filtered by reason; unknown or draft exercise is 404', async () => {
    const u = await makeUser();
    const all = (await app.inject({ method: 'GET', url: `/v1/exercises/${exSquat}/substitutes`, headers: h(u) })).json().data;
    expect(all).toHaveLength(2);
    const equipment = (await app.inject({ method: 'GET', url: `/v1/exercises/${exSquat}/substitutes?reason=equipment`, headers: h(u) })).json().data;
    expect(equipment).toEqual([{ id: expect.any(String), exercise_id: exGoblet, name: 'Goblet Squat', reason_code: 'equipment', note: 'No barbell or rack needed', provisional: true }]);
    expect((await app.inject({ method: 'GET', url: `/v1/exercises/${exSquat}/substitutes?reason=preference`, headers: h(u) })).json().data).toHaveLength(0);
    expect((await app.inject({ method: 'GET', url: `/v1/exercises/${exSquat}/substitutes?reason=bogus`, headers: h(u) })).statusCode).toBe(422);
    expect((await app.inject({ method: 'GET', url: `/v1/exercises/${exOther}/substitutes`, headers: h(u) })).json().data).toHaveLength(0);
    expect((await app.inject({ method: 'GET', url: `/v1/exercises/${exDraft}/substitutes`, headers: h(u) })).statusCode).toBe(404);
    expect((await app.inject({ method: 'GET', url: `/v1/exercises/${randomUUID()}/substitutes`, headers: h(u) })).statusCode).toBe(404);
  });

  it('substitute action swaps the entry, records audit and bumps the plan version', async () => {
    const u = await makeUser();
    const { plan, entryId } = await createPlan(u);

    const key = idem(), body = { to_exercise_id: exGoblet };
    const s1 = await app.inject({ method: 'POST', url: `/v1/plans/${plan.id}/exercises/${entryId}/substitute`, headers: h(u, { ...key, 'if-match': '"1"' }), payload: body });
    expect(s1.statusCode).toBe(200);
    expect(s1.json().data.entry.exercise_id).toBe(exGoblet);
    expect(s1.json().data.substitution).toMatchObject({ plan_exercise_id: entryId, from_exercise_id: exSquat, to_exercise_id: exGoblet, reason_code: 'equipment' });
    expect(s1.json().version).toBe(2); // plan version bumped

    // replaying the same operation must not duplicate the swap or the audit row
    const s2 = await app.inject({ method: 'POST', url: `/v1/plans/${plan.id}/exercises/${entryId}/substitute`, headers: h(u, { ...key, 'if-match': '"1"' }), payload: body });
    expect(s2.statusCode).toBe(200);
    expect(s2.json().data.substitution.id).toBe(s1.json().data.substitution.id);
    expect((await pool.query('select count(*)::int n from public.plan_exercise_substitutions where plan_exercise_id = $1', [entryId])).rows[0].n).toBe(1);

    const after = (await app.inject({ method: 'GET', url: `/v1/plans/${plan.id}`, headers: h(u) })).json().data;
    expect(after.days[0].exercises[0].exercise_id).toBe(exGoblet);
  });

  it('rejects stale version, missing rule, wrong entry and foreign plans', async () => {
    const [u, stranger] = await Promise.all([makeUser(), makeUser()]);
    const { plan, entryId } = await createPlan(u);
    const sub = (user: { token: string }, planId: string, eId: string, match: string, payload: object) =>
      app.inject({ method: 'POST', url: `/v1/plans/${planId}/exercises/${eId}/substitute`, headers: h(user, { ...idem(), 'if-match': match }), payload });

    expect((await sub(u, plan.id, entryId, '"7"', { to_exercise_id: exGoblet })).statusCode).toBe(409);          // stale If-Match
    expect((await sub(u, plan.id, entryId, '"1"', { to_exercise_id: exOther })).statusCode).toBe(422);          // no rule for pair
    expect((await sub(u, plan.id, entryId, '"1"', { to_exercise_id: exDraft })).statusCode).toBe(422);          // target not published
    expect((await sub(u, plan.id, randomUUID(), '"1"', { to_exercise_id: exGoblet })).statusCode).toBe(404);    // entry not in plan
    expect((await sub(u, randomUUID(), entryId, '"1"', { to_exercise_id: exGoblet })).statusCode).toBe(404);    // plan not found
    expect((await sub(stranger, plan.id, entryId, '"1"', { to_exercise_id: exGoblet })).statusCode).toBe(404);  // foreign plan invisible
    expect((await app.inject({ method: 'POST', url: `/v1/plans/${plan.id}/exercises/${entryId}/substitute`, headers: h(u, idem()), payload: { to_exercise_id: exGoblet } })).statusCode).toBe(422); // missing If-Match
    expect((await sub(u, plan.id, entryId, '"1"', { to_exercise_id: exGoblet, reason_code: 'injury' })).statusCode).toBe(422); // wrong reason for pair

    // entry is untouched after all the rejected attempts
    const after = (await app.inject({ method: 'GET', url: `/v1/plans/${plan.id}`, headers: h(u) })).json().data;
    expect(after.days[0].exercises[0].exercise_id).toBe(exSquat);
    expect((await pool.query('select count(*)::int n from public.plan_exercise_substitutions where plan_exercise_id = $1', [entryId])).rows[0].n).toBe(0);
  });
});
