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
  const email = `s${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool;
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });

// Roles are granted as superuser — there is deliberately no client write path on user_roles.
const grant = (userId: string, role: string) => pool.query('insert into public.user_roles (user_id, role) values ($1,$2) on conflict do nothing', [userId, role]);
const post = (u: { token: string }, url: string, payload: Record<string, unknown> = {}) => app.inject({ method: 'POST', url, headers: h(u, idem()), payload });
const get = (u: { token: string }, url: string) => app.inject({ method: 'GET', url, headers: h(u) });
async function link(trainer: Awaited<ReturnType<typeof makeUser>>, client: Awaited<ReturnType<typeof makeUser>>, shareDetails?: boolean) {
  const r = await post(trainer, '/v1/trainer/clients/invite', { id: randomUUID(), client_id: client.id });
  const l = r.json().data;
  await post(client, '/v1/me/trainer/accept', shareDetails === undefined ? {} : { share_details: shareDetails });
  return l;
}
async function workout(u: { token: string }) {
  return (await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(u, idem()), payload: { id: randomUUID(), title: 'Session', started_at: new Date().toISOString() } })).json().data;
}

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
});
afterAll(async () => { await app.close(); await pool.end(); });

describe('admin routes (F50)', () => {
  it('members get 403 on every admin route; no header or body key elevates them', async () => {
    const member = await makeUser();
    for (const url of ['/v1/admin/users', '/v1/admin/users?page=1&page_size=2', '/v1/admin/stats', '/v1/admin/audit-log', '/v1/admin/deletions', `/v1/admin/users/${member.id}`]) {
      expect((await get(member, url)).statusCode, url).toBe(403);
    }
    // cannot self-grant a role through the API even when asking nicely
    expect((await post(member, `/v1/admin/users/${member.id}/role`, { role: 'admin' })).statusCode).toBe(403);
    expect((await pool.query('select count(*)::int n from public.user_roles where user_id = $1', [member.id])).rows[0].n).toBe(0);
  });

  it('admin lists users paginated, sees detail without private media, reads audit/deletions/stats', async () => {
    const [a1, a2, a3, adm] = await Promise.all([makeUser(), makeUser(), makeUser(), makeUser()]);
    await grant(adm.id, 'admin');
    const p1 = (await get(adm, '/v1/admin/users?page=1&page_size=2')).json().data;
    expect(p1.users).toHaveLength(2);
    expect(p1.total).toBeGreaterThanOrEqual(4); // other test files create users concurrently
    expect(p1.page).toBe(1);
    const p2 = (await get(adm, '/v1/admin/users?page=2&page_size=2')).json().data;
    expect(p2.users.length).toBeGreaterThan(0);
    expect(p2.users.map((u: { id: string }) => u.id)).not.toContain(p1.users[0].id); // stable ordering, real pagination
    expect(p1.users[0]).toMatchObject({ id: expect.any(String), email: expect.any(String), tier: expect.any(String) });
    expect((await get(adm, '/v1/admin/users?page=1&page_size=101')).statusCode).toBe(422); // page_size capped at 100

    const detail = (await get(adm, `/v1/admin/users/${a1.id}`)).json().data;
    expect(detail).toMatchObject({ id: a1.id, email: expect.any(String), roles: [] });
    expect(detail).not.toHaveProperty('photos'); // private media is never projected
    expect(detail).not.toHaveProperty('measurements');
    expect((await get(adm, `/v1/admin/users/${randomUUID()}`)).statusCode).toBe(404);

    await workout(a1);
    expect((await get(adm, '/v1/admin/audit-log')).statusCode).toBe(200);
    const dels = (await get(adm, '/v1/admin/deletions')).json().data;
    expect(Array.isArray(dels)).toBe(true);
    const stats = (await get(adm, '/v1/admin/stats')).json().data;
    expect(stats.users_total).toBeGreaterThanOrEqual(4);
    expect(stats.users_by_tier.free).toBeGreaterThanOrEqual(4); // a1..a3 + adm are free-tier
    expect(stats.workouts_last_30d).toBeGreaterThanOrEqual(1); // at least a1's workout
    void a2; void a3;
  });

  it('role grant is audited, revoke works, and the last admin cannot self-demote', async () => {
    const [adm, target] = await Promise.all([makeUser(), makeUser()]);
    await grant(adm.id, 'admin');
    const grantRes = await post(adm, `/v1/admin/users/${target.id}/role`, { role: 'trainer' });
    expect(grantRes.statusCode).toBe(200);
    expect(grantRes.json().data.roles).toEqual(['trainer']);
    const audit = (await pool.query("select * from public.audit_log where action = 'role.grant' and target = $1 order by id desc limit 1", [target.id])).rows[0];
    expect(audit).toMatchObject({ actor_id: adm.id });
    expect(audit.detail).toMatchObject({ role: 'trainer' });

    // self-deny while being the only admin is refused (admins from earlier tests are
    // cleared as superuser so adm is deterministically the last one)
    await pool.query("delete from public.user_roles where role = 'admin' and user_id <> $1", [adm.id]);
    expect((await post(adm, `/v1/admin/users/${adm.id}/role`, { role: 'member' })).statusCode).toBe(409);
    expect((await post(adm, `/v1/admin/users/${target.id}/role`, { role: 'member' })).json().data.roles).toEqual([]);
    const revoke = (await pool.query("select * from public.audit_log where action = 'role.revoke' and target = $1", [target.id])).rows[0];
    expect(revoke.actor_id).toBe(adm.id);
    expect((await post(adm, `/v1/admin/users/${target.id}/role`, { role: 'superuser' })).statusCode).toBe(422);
  });
});

describe('trainer portal (F49)', () => {
  it('invite requires the trainer role; body-supplied role keys are rejected, not spoofed', async () => {
    const [member, client] = await Promise.all([makeUser(), makeUser()]);
    expect((await post(member, '/v1/trainer/clients/invite', { id: randomUUID(), client_id: client.id })).statusCode).toBe(403);
    // attempting to pass a role in the payload is rejected by the strict schema — never honored
    expect((await post(member, '/v1/trainer/clients/invite', { id: randomUUID(), client_id: client.id, role: 'trainer' })).statusCode).toBe(422);
    expect((await get(member, '/v1/trainer/clients')).statusCode).toBe(403);
    expect((await pool.query('select count(*)::int n from public.user_roles where user_id = $1', [member.id])).rows[0].n).toBe(0);
  });

  it('invite -> accept -> summary honors share_details (counts only when false)', async () => {
    const [trainer, client] = await Promise.all([makeUser(), makeUser()]);
    await grant(trainer.id, 'trainer');
    await workout(client);
    await workout(client);

    const inv = await post(trainer, '/v1/trainer/clients/invite', { id: randomUUID(), client_id: client.id });
    expect(inv.statusCode).toBe(201);
    const l = inv.json().data;
    expect(l).toMatchObject({ trainer_id: trainer.id, client_id: client.id, status: 'pending', share_details: false });

    const me = (await get(client, '/v1/me/trainer')).json().data;
    expect(me.incoming).toEqual([expect.objectContaining({ id: l.id, trainer_id: trainer.id })]);
    expect((await post(trainer, `/v1/trainer/clients/${l.id}/accept`)).statusCode).toBe(409); // trainer cannot accept own invite

    const acc = await post(client, `/v1/trainer/clients/${l.id}/accept`);
    expect(acc.statusCode).toBe(200);
    expect(acc.json().data.status).toBe('active');

    // share_details defaults to false: aggregate counts only, no session detail
    const sum = (await get(trainer, `/v1/trainer/clients/${l.id}/summary`)).json().data;
    expect(sum).toMatchObject({ client_id: client.id, share_details: false, workouts_30d: 2, current_streak_days: expect.any(Number) });
    expect(sum.current_streak_days).toBeGreaterThanOrEqual(1);
    expect(sum.last_active_at).toEqual(expect.any(String));
    expect(sum.recent_sessions).toEqual([]);

    // client grants detail consent -> sessions become visible
    await pool.query('update public.trainer_clients set share_details = true where id = $1', [l.id]);
    const sum2 = (await get(trainer, `/v1/trainer/clients/${l.id}/summary`)).json().data;
    expect(sum2.share_details).toBe(true);
    expect(sum2.recent_sessions).toHaveLength(2);
    expect(sum2).not.toHaveProperty('photos');

    const list = (await get(trainer, '/v1/trainer/clients')).json().data;
    expect(list).toEqual([expect.objectContaining({ id: l.id, status: 'active' })]);
    expect((await get(client, `/v1/trainer/clients/${l.id}/summary`)).statusCode).toBe(403); // summary is trainer-side only
  });

  it('client ends the relationship and the trainer loses access immediately', async () => {
    const [trainer, client] = await Promise.all([makeUser(), makeUser()]);
    await grant(trainer.id, 'trainer');
    const l = await link(trainer, client);
    expect((await get(trainer, `/v1/trainer/clients/${l.id}/summary`)).statusCode).toBe(200);

    const end = await post(client, '/v1/me/trainer/end');
    expect(end.statusCode).toBe(200);
    expect(end.json().data.status).toBe('ended');

    expect((await get(trainer, `/v1/trainer/clients/${l.id}/summary`)).statusCode).toBe(403); // access gone
    const me = (await get(client, '/v1/me/trainer')).json().data;
    expect(me.active).toHaveLength(0);
    expect(me.ended).toEqual([expect.objectContaining({ id: l.id })]);
    expect((await post(client, '/v1/me/trainer/accept')).statusCode).toBe(404); // nothing pending anymore
    expect((await post(trainer, `/v1/trainer/clients/${l.id}/end`)).statusCode).toBe(409); // already ended
  });

  it('either party can end; strangers cannot see or touch the link', async () => {
    const [trainer, client, stranger] = await Promise.all([makeUser(), makeUser(), makeUser()]);
    await grant(trainer.id, 'trainer');
    const l = await link(trainer, client);
    expect((await post(stranger, `/v1/trainer/clients/${l.id}/end`)).statusCode).toBe(404); // RLS hides the row
    const end = await post(trainer, `/v1/trainer/clients/${l.id}/end`);
    expect(end.statusCode).toBe(200);
    expect(end.json().data.status).toBe('ended');
  });
});
