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
  const email = `p${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool;
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });
const catalog = (u: { token: string }) => app.inject({ method: 'GET', url: '/v1/programs', headers: h(u) });
const bySlug = async (u: { token: string }, slug: string) => (await catalog(u)).json().data.find((t: { slug: string }) => t.slug === slug);
const draftId = randomUUID();

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  // An unpublished template to prove the catalog hides drafts (superuser insert).
  await pool.query(
    `insert into public.program_templates (id, slug, title, career_area, description, weeks, level, published)
     values ($1,'internal-review-draft','Internal Review Draft','law_enforcement','not ready',2,'intermediate',false)`,
    [draftId],
  );
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
});
afterAll(async () => {
  await pool.query('delete from public.program_templates where id = $1', [draftId]).catch(() => undefined);
  await app.close();
  await pool.end();
});

describe('program catalog (F19)', () => {
  it('lists published programs only, with honest source labels', async () => {
    const u = await makeUser();
    const r = await catalog(u);
    expect(r.statusCode).toBe(200);
    const data = r.json().data as { slug: string; source_label: string | null; source_version: string | null; career_area: string }[];
    expect(data.every((t) => 'source_label' in t && 'source_version' in t)).toBe(true);
    expect(data.some((t) => t.slug === 'internal-review-draft')).toBe(false); // unpublished hidden

    const tactical = data.find((t) => t.slug === 'tactical-conditioning-base');
    expect(tactical).toMatchObject({ career_area: 'general_tactical', level: 'beginner', weeks: 4, source_label: null, source_version: null });
    const fire = data.find((t) => t.slug === 'fire-service-fitness-foundation');
    expect(fire).toMatchObject({
      career_area: 'firefighting',
      source_label: 'Inspired by common fire-service PT components',
      source_version: 'v1-community',
    });

    // unpublished detail is invisible under RLS -> 404, not a leaked draft
    expect((await app.inject({ method: 'GET', url: `/v1/programs/${draftId}`, headers: h(u) })).statusCode).toBe(404);
    expect((await catalog({ token: 'nope' })).statusCode).toBe(401);
  });

  it('exposes the template day structure on detail', async () => {
    const u = await makeUser();
    const t = await bySlug(u, 'tactical-conditioning-base');
    const r = await app.inject({ method: 'GET', url: `/v1/programs/${t.id}`, headers: h(u) });
    expect(r.statusCode).toBe(200);
    const days = r.json().data.days as { week: number; day_index: number; title: string; exercises: { name: string; sets: number; reps: number }[] }[];
    expect(days).toHaveLength(12); // 4 weeks x 3 days
    expect(days[0]).toMatchObject({ week: 1, day_index: 0, title: 'Strength + Core' });
    expect(days[0]!.exercises[0]).toMatchObject({ name: 'Goblet Squat', sets: 3, reps: 10, equipment: 'dumbbell' });
    expect(days.map((d) => [d.week, d.day_index])).toEqual([...days.map((d) => [d.week, d.day_index])].sort((x, y) => x[0]! - y[0]! || x[1]! - y[1]!));
  });
});

describe('program enrollment (F19)', () => {
  it('enroll generates an adoptable plan visible in /v1/plans; replay is idempotent; double-enroll conflicts', async () => {
    const u = await makeUser();
    const t = await bySlug(u, 'tactical-conditioning-base');
    const key = idem(), body = { id: randomUUID() };

    const r1 = await app.inject({ method: 'POST', url: `/v1/programs/${t.id}/enroll`, headers: h(u, key), payload: body });
    expect(r1.statusCode).toBe(201);
    const enr = r1.json().data;
    expect(enr).toMatchObject({ id: body.id, owner_id: u.id, template_id: t.id, status: 'active' });
    expect(enr.plan_id).toEqual(expect.any(String));

    // same key replays the stored response, no second enrollment or plan
    const r2 = await app.inject({ method: 'POST', url: `/v1/programs/${t.id}/enroll`, headers: h(u, key), payload: body });
    expect(r2.statusCode).toBe(201);
    expect(r2.json().data.id).toBe(enr.id);
    expect((await pool.query('select count(*)::int n from public.program_enrollments where owner_id = $1', [u.id])).rows[0].n).toBe(1);

    // the generated plan is a real plan: visible and shaped like /v1/plans output
    const plans = (await app.inject({ method: 'GET', url: '/v1/plans', headers: h(u) })).json().data as { id: string; name: string; days: { name: string; position: number }[] }[];
    const plan = plans.find((p) => p.id === enr.plan_id);
    expect(plan).toBeTruthy();
    expect(plan!.name).toBe('Tactical Conditioning Base');
    expect(plan!.days).toHaveLength(12);
    expect(plan!.days[0]).toMatchObject({ position: 0, name: 'W1 Strength + Core' });
    expect((await app.inject({ method: 'GET', url: `/v1/plans/${enr.plan_id}`, headers: h(u) })).statusCode).toBe(200);

    // a genuinely new enroll attempt while active -> 409 with current enrollment
    const r3 = await app.inject({ method: 'POST', url: `/v1/programs/${t.id}/enroll`, headers: h(u, idem()), payload: { id: randomUUID() } });
    expect(r3.statusCode).toBe(409);
    expect(r3.json().current.id).toBe(enr.id);
  });

  it('complete/drop require If-Match and an active enrollment; dropping frees re-enroll', async () => {
    const u = await makeUser();
    const t = await bySlug(u, 'fire-service-fitness-foundation');
    const enroll = (payload: object, key = idem()) => app.inject({ method: 'POST', url: `/v1/programs/${t.id}/enroll`, headers: h(u, key), payload });
    const enr = (await enroll({ id: randomUUID() })).json().data;

    const stale = await app.inject({ method: 'POST', url: `/v1/programs/enrollments/${enr.id}/complete`, headers: h(u, { ...idem(), 'if-match': '"9"' }), payload: {} });
    expect(stale.statusCode).toBe(409);
    expect(stale.json().current.version).toBe(1);
    expect((await app.inject({ method: 'POST', url: `/v1/programs/enrollments/${enr.id}/complete`, headers: h(u, idem()), payload: {} })).statusCode).toBe(422); // missing If-Match

    const done = await app.inject({ method: 'POST', url: `/v1/programs/enrollments/${enr.id}/complete`, headers: h(u, { ...idem(), 'if-match': '"1"' }), payload: {} });
    expect(done.statusCode).toBe(200);
    expect(done.json().data).toMatchObject({ status: 'completed', version: 2 });
    // completed is terminal for these transitions
    expect((await app.inject({ method: 'POST', url: `/v1/programs/enrollments/${enr.id}/drop`, headers: h(u, { ...idem(), 'if-match': '"2"' }), payload: {} })).statusCode).toBe(409);

    // new active enrollment on the same template is allowed once the old one completed
    const enr2 = (await enroll({ id: randomUUID() })).json().data;
    expect(enr2.status).toBe('active');
    const dropped = await app.inject({ method: 'POST', url: `/v1/programs/enrollments/${enr2.id}/drop`, headers: h(u, { ...idem(), 'if-match': '"1"' }), payload: {} });
    expect(dropped.statusCode).toBe(200);
    expect(dropped.json().data.status).toBe('dropped');
  });

  it('enrollments are isolated per owner under RLS', async () => {
    const [a, b] = await Promise.all([makeUser(), makeUser()]);
    const t = await bySlug(a, 'tactical-conditioning-base');
    const enr = (await app.inject({ method: 'POST', url: `/v1/programs/${t.id}/enroll`, headers: h(a, idem()), payload: { id: randomUUID() } })).json().data;

    // B cannot see the enrollment, cannot transition it, cannot see A's generated plan
    expect((await app.inject({ method: 'POST', url: `/v1/programs/enrollments/${enr.id}/drop`, headers: h(b, { ...idem(), 'if-match': '"1"' }), payload: {} })).statusCode).toBe(404);
    expect((await app.inject({ method: 'GET', url: `/v1/plans/${enr.plan_id}`, headers: h(b) })).statusCode).toBe(404);
    const rows = await withUser(pool, b.id, (c) => c.query('select count(*)::int n from public.program_enrollments').then((r) => r.rows[0].n));
    expect(rows).toBe(0);
    // ...but B can still see the published template itself
    expect((await app.inject({ method: 'GET', url: `/v1/programs/${t.id}`, headers: h(b) })).statusCode).toBe(200);
  });
});
