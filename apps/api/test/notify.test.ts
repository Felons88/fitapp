import { execSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import pg from 'pg';
import type { PoolClient } from 'pg';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import type { FastifyInstance } from 'fastify';
import { buildApp } from '../src/app.js';
import { jwksVerifier } from '../src/auth.js';

const status = JSON.parse(execSync('supabase status -o json', { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }));
const API = status.API_URL as string;
const admin = { apikey: status.SECRET_KEY as string, authorization: `Bearer ${status.SERVICE_ROLE_KEY}`, 'content-type': 'application/json' };
async function makeUser() {
  const email = `n${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool;
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });
const ALL_ON = {
  workout_reminders: true, recovery_reminders: true, hydration_reminders: true, weekly_report: true,
  prs: true, achievements: true, challenge_updates: true, friend_activity: true, security: true,
};
const putPrefs = (u: { token: string }, match: string | null, body: object) =>
  app.inject({ method: 'PUT', url: '/v1/notifications/preferences', headers: h(u, { ...idem(), ...(match === null ? {} : { 'if-match': `"${match}"` }) }), payload: body });
const getPrefs = (u: { token: string }) => app.inject({ method: 'GET', url: '/v1/notifications/preferences', headers: h(u) });
const putBody = (over: object = {}) => ({ categories: ALL_ON, quiet_hours: null, timezone: 'UTC', push_enabled: true, ...over });

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
});
afterAll(async () => { await app.close(); await pool.end(); });

describe('notification preferences (F44)', () => {
  it('GET returns defaults before any write; PUT full-replaces with If-Match', async () => {
    const u = await makeUser();
    const d = (await getPrefs(u)).json().data;
    expect(d).toMatchObject({ categories: ALL_ON, quiet_hours: null, timezone: 'UTC', push_enabled: true, version: 0 });

    expect((await putPrefs(u, null, putBody())).statusCode).toBe(422); // missing If-Match
    expect((await putPrefs(u, '3', putBody())).statusCode).toBe(409); // row does not exist yet
    const create = await putPrefs(u, '0', putBody({ timezone: 'Europe/Berlin' }));
    expect(create.statusCode).toBe(200);
    expect(create.json().data).toMatchObject({ timezone: 'Europe/Berlin', version: 1 });

    const upd = await putPrefs(u, '1', putBody({ quiet_hours: { start: '22:00', end: '07:00' }, push_enabled: false }));
    expect(upd.statusCode).toBe(200);
    expect(upd.json().data).toMatchObject({ quiet_hours: { start: '22:00', end: '07:00' }, push_enabled: false, version: 2 });

    const stale = await putPrefs(u, '1', putBody());
    expect(stale.statusCode).toBe(409);
    expect(stale.json().current.version).toBe(2);
    expect((await getPrefs(u)).json().data.version).toBe(2);
  });

  it('rejects unknown categories, malformed quiet hours and bad timezones', async () => {
    const u = await makeUser();
    expect((await putPrefs(u, '0', putBody({ categories: { ...ALL_ON, bogus: true } }))).statusCode).toBe(422);
    expect((await putPrefs(u, '0', putBody({ categories: { ...ALL_ON, prs: undefined } }))).statusCode).toBe(422);
    expect((await putPrefs(u, '0', putBody({ quiet_hours: { start: '25:00', end: '07:00' } }))).statusCode).toBe(422);
    expect((await putPrefs(u, '0', putBody({ timezone: 'Not/AZone' }))).statusCode).toBe(422);
    expect((await putPrefs(u, '0', { categories: ALL_ON, owner_id: u.id })).statusCode).toBe(422); // no client-supplied owner
  });
});

describe('device tokens (F44)', () => {
  it('register is idempotent, revoke is soft and re-register reactivates', async () => {
    const u = await makeUser();
    const reg = (token: string, platform = 'fcm') =>
      app.inject({ method: 'POST', url: '/v1/notifications/devices', headers: h(u, idem()), payload: { platform, token } });
    const del = (token: string) => app.inject({ method: 'DELETE', url: `/v1/notifications/devices/${encodeURIComponent(token)}`, headers: h(u, idem()) });

    const r1 = await reg('tok-aaa');
    expect(r1.statusCode).toBe(201);
    const r2 = await reg('tok-aaa', 'apns'); // same token, updated platform: no duplicate
    expect(r2.statusCode).toBe(200);
    expect(r2.json().data.id).toBe(r1.json().data.id);
    expect(r2.json().data.platform).toBe('apns');
    expect((await reg('tok-bbb', 'web')).statusCode).toBe(201);
    expect((await pool.query('select count(*)::int n from public.device_tokens where owner_id = $1', [u.id])).rows[0].n).toBe(2);

    const gone = await del('tok-aaa');
    expect(gone.statusCode).toBe(200);
    expect(gone.json().data.revoked_at).not.toBeNull();
    expect((await del('tok-aaa')).statusCode).toBe(200); // already revoked: idempotent
    expect((await del('tok-unknown')).statusCode).toBe(404);
    expect((await app.inject({ method: 'POST', url: '/v1/notifications/devices', headers: h(u, idem()), payload: { token: 'no-platform' } })).statusCode).toBe(422); // missing platform
    expect((await app.inject({ method: 'POST', url: '/v1/notifications/devices', headers: h(u, idem()), payload: { platform: 'pigeon', token: 'bad-plat' } })).statusCode).toBe(422); // unknown platform

    const back = await reg('tok-aaa');
    expect(back.statusCode).toBe(200);
    expect(back.json().data.revoked_at).toBeNull();
  });
});

describe('scheduled notifications + test endpoint (F44)', () => {
  it('POST /v1/notifications/test schedules due now and appears in the feed', async () => {
    const u = await makeUser();
    const r = await app.inject({ method: 'POST', url: '/v1/notifications/test', headers: h(u, idem()), payload: { category: 'security' } });
    expect(r.statusCode).toBe(201);
    expect(r.json().data).toMatchObject({ owner_id: u.id, category: 'security', status: 'pending' });
    const feed = (await app.inject({ method: 'GET', url: '/v1/notifications', headers: h(u) })).json().data;
    expect(feed.scheduled.map((s: { id: string }) => s.id)).toContain(r.json().data.id);
    expect(feed.sends).toHaveLength(0);
    expect((await app.inject({ method: 'POST', url: '/v1/notifications/test', headers: h(u, idem()), payload: { category: 'nope' } })).statusCode).toBe(422);
  });

  it('schedule_notification stores skipped_pref when the category is opted out', async () => {
    const u = await makeUser();
    expect((await putPrefs(u, '0', putBody({ categories: { ...ALL_ON, prs: false } }))).statusCode).toBe(200);
    const r = await app.inject({ method: 'POST', url: '/v1/notifications/test', headers: h(u, idem()), payload: { category: 'prs' } });
    expect(r.statusCode).toBe(201); // the row is still stored, honestly marked skipped
    expect(r.json().data.status).toBe('skipped_pref');
    const feed = (await app.inject({ method: 'GET', url: '/v1/notifications', headers: h(u) })).json().data;
    expect(feed.scheduled[0].status).toBe('skipped_pref');
  });

  it('quiet hours are stored but never block scheduling (dispatch decides)', async () => {
    const u = await makeUser();
    // quiet window that covers the whole UTC day
    expect((await putPrefs(u, '0', putBody({ quiet_hours: { start: '00:00', end: '23:59' }, timezone: 'UTC' }))).statusCode).toBe(200);
    const r = await app.inject({ method: 'POST', url: '/v1/notifications/test', headers: h(u, idem()), payload: { category: 'workout_reminders' } });
    expect(r.json().data.status).toBe('pending');
  });

  it('clients cannot write scheduled_notifications directly nor schedule for others', async () => {
    const u = await makeUser(), other = await makeUser();
    const asUser = async <T>(uid: string, fn: (c: PoolClient) => Promise<T>) => {
      const c = await pool.connect();
      try {
        await c.query('begin');
        await c.query('set local role authenticated');
        await c.query("select set_config('request.jwt.claims', $1, true)", [JSON.stringify({ sub: uid, role: 'authenticated' })]);
        return await fn(c);
      } finally {
        await c.query('rollback').catch(() => undefined);
        c.release();
      }
    };
    await expect(
      asUser(u.id, (c) => c.query("insert into public.scheduled_notifications (owner_id, category, send_at, title) values ($1,'security',now(),'x')", [u.id])),
    ).rejects.toMatchObject({ code: '42501' });
    await expect(
      asUser(u.id, (c) => c.query('select public.schedule_notification($1,$2,now(),$3,$4,$5::jsonb,$6)', [other.id, 'security', 'x', '', '{}', null])),
    ).rejects.toMatchObject({ code: '42501' });
    const { rows } = await asUser(u.id, (c) => c.query('select * from public.schedule_notification($1,$2,now(),$3,$4,$5::jsonb,$6)', [u.id, 'security', 'x', '', '{}', null]));
    expect(rows[0].status).toBe('pending');
  });
});

describe('RLS isolation (F44)', () => {
  it('user B sees nothing of A: prefs, devices, scheduled, sends', async () => {
    const a = await makeUser(), b = await makeUser();
    await putPrefs(a, '0', putBody({ timezone: 'Asia/Tokyo' }));
    await app.inject({ method: 'POST', url: '/v1/notifications/devices', headers: h(a, idem()), payload: { platform: 'fcm', token: 'a-tok' } });
    await app.inject({ method: 'POST', url: '/v1/notifications/test', headers: h(a, idem()), payload: { category: 'security' } });

    expect((await getPrefs(b)).json().data.version).toBe(0); // defaults, not A's row
    const feed = (await app.inject({ method: 'GET', url: '/v1/notifications', headers: h(b) })).json().data;
    expect(feed.scheduled).toHaveLength(0);
    expect(feed.sends).toHaveLength(0);
    // A's device token is invisible to B: revoke attempt hits no rows -> 404
    expect((await app.inject({ method: 'DELETE', url: '/v1/notifications/devices/a-tok', headers: h(b, idem()) })).statusCode).toBe(404);
    expect((await pool.query("select count(*)::int n from public.device_tokens where owner_id = $1 and revoked_at is null", [a.id])).rows[0].n).toBe(1);
  });
});
