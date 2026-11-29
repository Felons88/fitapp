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
const exerciseId = randomUUID();
const h = (u: { token: string }, x: Record<string, string> = {}) => ({ authorization: `Bearer ${u.token}`, ...x });
const idem = () => ({ 'idempotency-key': randomUUID() });

const request = (u: { token: string }, friend: string, key = idem(), id = randomUUID()) =>
  app.inject({ method: 'POST', url: '/v1/friends/requests', headers: h(u, key), payload: { id, friend_id: friend } });
const act = (u: { token: string }, url: string) => app.inject({ method: 'POST', url, headers: h(u, idem()), payload: {} });
const friends = (u: { token: string }) => app.inject({ method: 'GET', url: '/v1/friends', headers: h(u) });
async function befriend(x: Awaited<ReturnType<typeof makeUser>>, y: Awaited<ReturnType<typeof makeUser>>) {
  const r = await request(x, y.id);
  const pair = r.json().data.id;
  await act(y, `/v1/friendships/${pair}/accept`);
  return pair;
}
const window = () => ({ starts_at: new Date(Date.now() - 86400e3).toISOString(), ends_at: new Date(Date.now() + 86400e3).toISOString() });
async function logSet(u: { token: string }, reps: number) {
  const w = (await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(u, idem()), payload: { id: randomUUID(), title: 'Session', started_at: new Date().toISOString() } })).json().data;
  await app.inject({ method: 'POST', url: `/v1/workouts/${w.id}/sets`, headers: h(u, idem()), payload: { id: randomUUID(), exercise_id: exerciseId, set_index: 0, reps, weight: 60, unit: 'kg', source: 'manual', performed_at: new Date().toISOString() } });
  return w;
}

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  await pool.query("insert into public.exercises (id, slug, name, pattern, difficulty, status) values ($1,$2,'Squat','squat','beginner','published')", [exerciseId, `squat-${exerciseId}`]);
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
});
afterAll(async () => { await app.close(); await pool.end(); });

describe('friend requests (F43)', () => {
  it('request -> accept -> both sides list each other; replay is idempotent', async () => {
    const [a, b] = await Promise.all([makeUser(), makeUser()]);
    const key = idem(), body = { id: randomUUID(), friend_id: b.id };
    const r1 = await app.inject({ method: 'POST', url: '/v1/friends/requests', headers: h(a, key), payload: body });
    expect(r1.statusCode).toBe(201);
    expect(r1.json().data).toMatchObject({ owner_id: a.id, friend_id: b.id, status: 'pending' });
    const r2 = await app.inject({ method: 'POST', url: '/v1/friends/requests', headers: h(a, key), payload: body });
    expect(r2.statusCode).toBe(201);
    expect(r2.json().data.id).toBe(r1.json().data.id);
    expect((await pool.query('select count(*)::int n from public.friendship_pairs where owner_id = $1', [a.id])).rows[0].n).toBe(1);

    const pair = r1.json().data.id;
    const bView = (await friends(b)).json().data;
    expect(bView.incoming).toEqual([{ id: pair, from: a.id, requested_at: expect.any(String) }]);
    expect(bView.friends).toHaveLength(0);

    expect((await act(a, `/v1/friendships/${pair}/accept`)).statusCode).toBe(409); // requester cannot accept own request
    const ok = await act(b, `/v1/friendships/${pair}/accept`);
    expect(ok.statusCode).toBe(200);
    expect(ok.json().data.status).toBe('accepted');

    expect((await friends(a)).json().data.friends).toEqual([{ id: pair, friend_id: b.id, since: expect.any(String) }]);
    expect((await friends(b)).json().data.friends).toEqual([{ id: pair, friend_id: a.id, since: expect.any(String) }]);
    expect((await request(a, b.id)).statusCode).toBe(409); // already friends
  });

  it('decline leaves no friendship and self-friending is rejected', async () => {
    const [c, d] = await Promise.all([makeUser(), makeUser()]);
    const pair = (await request(c, d.id)).json().data.id;
    const r = await act(d, `/v1/friendships/${pair}/decline`);
    expect(r.statusCode).toBe(200);
    expect(r.json().data.status).toBe('declined');
    expect((await friends(c)).json().data.friends).toHaveLength(0);
    expect((await friends(d)).json().data.friends).toHaveLength(0);
    expect((await act(c, `/v1/friendships/${pair}/revoke`)).statusCode).toBe(409); // never became friends
    expect((await request(c, c.id)).statusCode).toBe(422);
    expect((await request(c, randomUUID())).statusCode).toBe(422); // unknown user FK
  });

  it('block hides the pair from the blocked member and rejects a new request', async () => {
    const [e, f] = await Promise.all([makeUser(), makeUser()]);
    const pair = await befriend(e, f);
    const r = await act(f, `/v1/friendships/${pair}/block`);
    expect(r.statusCode).toBe(200);
    expect(r.json().data).toMatchObject({ status: 'blocked', blocked_by: f.id });

    const fView = (await friends(f)).json().data;
    expect(fView.friends).toHaveLength(0);
    expect(fView.blocked).toEqual([{ id: pair, blocked_id: e.id }]);
    const eView = (await friends(e)).json().data;
    expect(JSON.stringify(eView)).not.toContain(pair); // pair fully hidden from the blocked member
    expect((await request(e, f.id)).statusCode).toBe(409); // new request rejected by live-pair index
    expect((await request(f, e.id)).statusCode).toBe(409);
    expect((await app.inject({ method: 'GET', url: `/v1/friends/${e.id}/activity`, headers: h(f) })).statusCode).toBe(403); // access removed immediately
  });

  it('exposes a friend activity only when visibility is friends', async () => {
    const [g, h2, stranger] = await Promise.all([makeUser(), makeUser(), makeUser()]);
    await befriend(g, h2);
    expect((await app.inject({ method: 'GET', url: `/v1/friends/${g.id}/activity`, headers: h(h2) })).statusCode).toBe(403); // default private
    const set = await app.inject({ method: 'POST', url: '/v1/me/visibility', headers: h(g, idem()), payload: { visibility: 'friends' } });
    expect(set.statusCode).toBe(200);
    expect(set.json().data.visibility).toBe('friends');
    const act2 = await app.inject({ method: 'GET', url: `/v1/friends/${g.id}/activity`, headers: h(h2) });
    expect(act2.statusCode).toBe(200);
    expect(act2.json().data.friend_id).toBe(g.id);
    expect(Array.isArray(act2.json().data.recent_sessions)).toBe(true);
    expect((await app.inject({ method: 'GET', url: `/v1/friends/${g.id}/activity`, headers: h(stranger) })).statusCode).toBe(403); // not a friend
    expect((await app.inject({ method: 'POST', url: '/v1/me/visibility', headers: h(g, idem()), payload: { visibility: 'public' } })).statusCode).toBe(422);
  });
});

describe('challenges (F46)', () => {
  it('invite -> join -> progress is computed from real logged reps', async () => {
    const [a, b, stranger] = await Promise.all([makeUser(), makeUser(), makeUser()]);
    await befriend(a, b);
    await logSet(a, 10);
    await logSet(a, 12);
    await logSet(b, 7);

    const ch = (await app.inject({ method: 'POST', url: '/v1/challenges', headers: h(a, idem()), payload: { id: randomUUID(), title: 'Rep race', goal_type: 'reps', goal_target: 50, join_policy: 'invite', invite_ids: [b.id], ...window() } })).json().data;
    expect(ch).toMatchObject({ owner_id: a.id, status: 'active', join_policy: 'invite' });
    expect((await app.inject({ method: 'GET', url: `/v1/challenges/${ch.id}`, headers: h(b) })).json().data.members).toEqual(
      expect.arrayContaining([expect.objectContaining({ member_id: a.id, status: 'joined' }), expect.objectContaining({ member_id: b.id, status: 'invited' })]),
    );
    expect((await act(stranger, `/v1/challenges/${ch.id}/join`)).statusCode).toBe(403); // not invited, not friend
    expect((await act(b, `/v1/challenges/${ch.id}/join`)).json().data.status).toBe('joined');

    const p = (await app.inject({ method: 'GET', url: `/v1/challenges/${ch.id}/progress`, headers: h(a) })).json().data;
    const val = (id: string) => p.progress.find((x: { member_id: string }) => x.member_id === id)?.value;
    expect(val(a.id)).toBe(22); // 10 + 12 real reps
    expect(val(b.id)).toBe(7);
    expect((await app.inject({ method: 'GET', url: `/v1/challenges/${ch.id}/progress`, headers: h(stranger) })).statusCode).toBe(403); // non-member sees nothing
    expect((await app.inject({ method: 'GET', url: `/v1/challenges/${randomUUID()}/progress`, headers: h(a) })).statusCode).toBe(404);

    expect((await act(b, `/v1/challenges/${ch.id}/leave`)).json().data.status).toBe('left');
    const p2 = (await app.inject({ method: 'GET', url: `/v1/challenges/${ch.id}/progress`, headers: h(a) })).json().data;
    expect(p2.progress).toHaveLength(1); // only joined members remain
    expect((await app.inject({ method: 'GET', url: `/v1/challenges/${ch.id}/progress`, headers: h(b) })).statusCode).toBe(403); // left member loses access
  });

  it('open-to-friends challenge: friend joins, sessions count real completed workouts, owner ends it', async () => {
    const [a, b, stranger] = await Promise.all([makeUser(), makeUser(), makeUser()]);
    await befriend(a, b);
    const w = (await app.inject({ method: 'POST', url: '/v1/workouts', headers: h(a, idem()), payload: { id: randomUUID(), title: 'Done', started_at: new Date().toISOString() } })).json().data;
    await app.inject({ method: 'PATCH', url: `/v1/workouts/${w.id}`, headers: h(a, { ...idem(), 'if-match': '"1"' }), payload: { status: 'completed' } });

    const ch = (await app.inject({ method: 'POST', url: '/v1/challenges', headers: h(a, idem()), payload: { id: randomUUID(), title: 'Three sessions', goal_type: 'sessions', goal_target: 3, join_policy: 'friends', ...window() } })).json().data;
    expect((await friends(b)).statusCode).toBe(200);
    expect((await app.inject({ method: 'GET', url: `/v1/challenges/${ch.id}`, headers: h(b) })).statusCode).toBe(200); // visible to owner's friends
    expect((await app.inject({ method: 'GET', url: `/v1/challenges/${ch.id}`, headers: h(stranger) })).statusCode).toBe(404); // invisible otherwise
    expect((await act(stranger, `/v1/challenges/${ch.id}/join`)).statusCode).toBe(403);
    expect((await act(b, `/v1/challenges/${ch.id}/join`)).json().data.status).toBe('joined');

    const p = (await app.inject({ method: 'GET', url: `/v1/challenges/${ch.id}/progress`, headers: h(b) })).json().data;
    const val = (id: string) => p.progress.find((x: { member_id: string }) => x.member_id === id)?.value;
    expect(val(a.id)).toBe(1); // exactly one completed session in the window
    expect(val(b.id)).toBe(0);

    expect((await act(b, `/v1/challenges/${ch.id}/end`)).statusCode).toBe(403); // only the owner ends it
    const end = await act(a, `/v1/challenges/${ch.id}/end`);
    expect(end.statusCode).toBe(200);
    expect(end.json().data.status).toBe('ended');
    expect((await act(a, `/v1/challenges/${ch.id}/end`)).statusCode).toBe(409); // already ended
  });

  it('rejects invalid payloads and non-friend invitees', async () => {
    const [a, stranger] = await Promise.all([makeUser(), makeUser()]);
    const base = { id: randomUUID(), title: 'x', goal_type: 'reps', goal_target: 10, join_policy: 'invite', ...window() };
    expect((await app.inject({ method: 'POST', url: '/v1/challenges', headers: h(a, idem()), payload: { ...base, goal_target: 0 } })).statusCode).toBe(422);
    expect((await app.inject({ method: 'POST', url: '/v1/challenges', headers: h(a, idem()), payload: { ...base, ends_at: base.starts_at } })).statusCode).toBe(422);
    expect((await app.inject({ method: 'POST', url: '/v1/challenges', headers: h(a, idem()), payload: { ...base, invite_ids: [stranger.id] } })).statusCode).toBe(422); // invitees must be friends
    expect((await app.inject({ method: 'POST', url: '/v1/challenges', headers: h(a, idem()), payload: { ...base, owner_id: stranger.id } })).statusCode).toBe(422); // no client-supplied owner
  });
});
