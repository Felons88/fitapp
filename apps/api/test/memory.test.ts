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
  const email = `m${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool;
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });
const consent = (u: { token: string }, granted = true, purpose = 'coach_memory') =>
  app.inject({ method: 'POST', url: '/v1/privacy/consents', headers: h(u, idem()), payload: { purpose, granted, policy_version: 'v1' } });
const getAll = (u: { token: string }) => app.inject({ method: 'GET', url: '/v1/me/memory', headers: h(u) });
const context = (u: { token: string }, purpose = 'coaching') => app.inject({ method: 'GET', url: `/v1/me/memory/context?purpose=${purpose}`, headers: h(u) });
const put = (u: { token: string }, key: string, payload: object, match?: string) =>
  app.inject({ method: 'PUT', url: `/v1/me/memory/${key}`, headers: h(u, { ...idem(), ...(match ? { 'if-match': match } : {}) }), payload });
const del = (u: { token: string }, key: string) => app.inject({ method: 'DELETE', url: `/v1/me/memory/${key}`, headers: h(u, idem()) });

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
});
afterAll(async () => { await app.close(); await pool.end(); });

describe('coach memory (F10)', () => {
  it('writes require personalization consent; context is consent-gated and purpose-filtered', async () => {
    const a = await makeUser();
    expect((await context(a)).statusCode).toBe(403); // no consent recorded yet
    expect((await put(a, 'goal', { value: 'strength' })).statusCode).toBe(403); // writes gated too

    expect((await consent(a, true)).statusCode).toBe(201);
    const g = await put(a, 'goal', { value: 'strength' });
    expect(g.statusCode).toBe(201);
    expect(g.json().data).toMatchObject({ key: 'goal', provenance: 'user_stated', confidence: 1, provisional: false, consent_basis: 'personalization' });
    await put(a, 'report_note', { value: 'prefers charts', consent_basis: 'reports' });

    const coach = (await context(a, 'coaching')).json().data;
    expect(coach.memories.map((m: { key: string }) => m.key)).toEqual(['goal']); // reports-only key excluded
    const reps = (await context(a, 'reports')).json().data;
    expect(reps.memories.map((m: { key: string }) => m.key).sort()).toEqual(['goal', 'report_note']); // personalization serves every purpose

    expect((await consent(a, false)).statusCode).toBe(201); // revoke
    expect((await context(a)).statusCode).toBe(403); // AI read blocked immediately
    expect((await put(a, 'goal', { value: 'x' }, '"1"')).statusCode).toBe(403); // writes blocked too
    expect((await getAll(a)).statusCode).toBe(200); // own-data inspection never blocked
    expect((await del(a, 'report_note')).statusCode).toBe(200); // deletion never blocked
  });

  it('accepts a personalization-purpose grant as the memory consent gate', async () => {
    const u = await makeUser();
    // 'personalization' is the spec-named consent purpose; the privacy API's
    // purpose enum does not expose it yet, so the grant is recorded directly.
    await pool.query(
      `insert into public.consent_events (owner_id, purpose, granted, policy_version, client_operation_id)
       values ($1, 'personalization', true, 'v1', $2)`,
      [u.id, randomUUID()],
    );
    expect((await context(u)).statusCode).toBe(200);
    expect((await put(u, 'goal', { value: 'strength' })).statusCode).toBe(201);
    // a later coach_memory revoke overrides the older personalization grant
    await consent(u, false);
    expect((await context(u)).statusCode).toBe(403);
  });

  it('upserts user_stated with If-Match optimistic concurrency', async () => {
    const u = await makeUser();
    await consent(u);
    const c = await put(u, 'dietary_pref', { value: 'vegetarian' });
    expect(c.statusCode).toBe(201);
    expect(c.json().version).toBe(1);

    const stale = await put(u, 'dietary_pref', { value: 'vegan' });
    expect(stale.statusCode).toBe(409); // If-Match required to edit
    expect(stale.json().current.version).toBe(1);

    const ok = await put(u, 'dietary_pref', { value: 'vegan' }, '"1"');
    expect(ok.statusCode).toBe(200);
    expect(ok.json().data.value).toBe('vegan');
    expect(ok.json().version).toBe(2);

    expect((await put(u, 'dietary_pref', { value: 'pescatarian' }, '"1"')).statusCode).toBe(409); // stale version
    const replay = await put(u, 'equipment_note', { value: 'dumbbells only' });
    expect(replay.statusCode).toBe(201);
  });

  it('rejects invalid keys, missing value, and client-supplied provenance', async () => {
    const u = await makeUser();
    await consent(u);
    expect((await put(u, 'Bad Key!', { value: 1 })).statusCode).toBe(422);
    expect((await put(u, 'goal', { consent_basis: 'coaching' })).statusCode).toBe(422); // value required
    expect((await put(u, 'goal', { value: 'x', provenance: 'ai_inferred' })).statusCode).toBe(422); // strict body
    expect((await put(u, 'goal', { value: 'x', consent_basis: 'diagnosis' })).statusCode).toBe(422);
    expect((await app.inject({ method: 'GET', url: '/v1/me/memory', headers: {} })).statusCode).toBe(401);
    expect((await context(u, 'diagnosis')).statusCode).toBe(422); // unknown purpose
  });

  it('owner isolation: B never sees A memories; delete removes retrieval eligibility', async () => {
    const [a, b] = await Promise.all([makeUser(), makeUser()]);
    await consent(a); await consent(b);
    await put(a, 'goal', { value: 'hypertrophy' });
    await put(b, 'goal', { value: 'endurance' });

    const aView = (await getAll(a)).json().data.map((m: { key: string }) => m.key);
    expect(aView).toEqual(['goal']);
    const bCtx = (await context(b)).json().data;
    expect(bCtx.memories[0].value).toBe('endurance'); // B sees own value, never A's
    expect(JSON.stringify(bCtx)).not.toContain('hypertrophy');

    expect((await del(a, 'goal')).statusCode).toBe(200);
    expect((await getAll(a)).json().data).toHaveLength(0);
    expect((await context(a)).json().data.memories).toHaveLength(0); // no retrieval after delete
    expect((await del(a, 'goal')).statusCode).toBe(404);
    expect((await del(b, 'nonexistent')).statusCode).toBe(404);
  });

  it('ai_inferred memory is flagged provisional and can never be asserted certain', async () => {
    const u = await makeUser();
    await pool.query(
      `insert into public.coach_memory (owner_id, key, value, provenance, confidence, consent_basis)
       values ($1, 'recovery_hint', '"likely under-slept"', 'ai_inferred', 0.4, 'coaching')`,
      [u.id],
    );
    await expect(
      pool.query(`insert into public.coach_memory (owner_id, key, value, provenance, confidence) values ($1, 'bad', '1', 'ai_inferred', 1)`, [u.id]),
    ).rejects.toMatchObject({ code: '23514' }); // inferred can never be certain

    const all = (await getAll(u)).json().data;
    expect(all).toEqual([expect.objectContaining({ key: 'recovery_hint', provenance: 'ai_inferred', provisional: true, confidence: 0.4 })]);

    // user edits the inference: it becomes user_stated fact at full confidence
    await consent(u);
    const fix = await put(u, 'recovery_hint', { value: 'sleep 8h target' }, '"1"');
    expect(fix.statusCode).toBe(200);
    expect(fix.json().data).toMatchObject({ provenance: 'user_stated', confidence: 1, provisional: false });
  });
});
