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
  const email = `g${randomUUID()}@test.local`, password = randomUUID();
  const user = (await (await fetch(`${API}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password, email_confirm: true }) })).json()) as { id: string };
  const login = await fetch(`${API}/auth/v1/token?grant_type=password`, { method: 'POST', headers: { apikey: status.ANON_KEY, 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  return { id: user.id, token: ((await login.json()) as { access_token: string }).access_token };
}
let app: FastifyInstance, pool: pg.Pool;

beforeAll(async () => {
  pool = new pg.Pool({ connectionString: status.DB_URL });
  app = buildApp({ pool, logLevel: 'silent', verify: jwksVerifier({ jwksUrl: `${API}/auth/v1/.well-known/jwks.json`, issuer: `${API}/auth/v1`, audience: 'authenticated' }) });
  await app.ready();
}, 60_000);
afterAll(async () => { await app.close(); await pool.end(); });

const gen = (u: { token: string }, body: Record<string, unknown>) =>
  app.inject({ method: 'POST', url: '/v1/plans/generate', headers: { authorization: `Bearer ${u.token}` }, payload: body });

describe('plan generation (F11)', () => {
  it('generates a draft plan for a valid request', async () => {
    const u = await makeUser();
    const r = await gen(u, { goal: 'strength', experience: 'beginner', days_per_week: 3, equipment: ['barbell', 'dumbbell'] });
    expect(r.statusCode).toBe(200);
    const d = r.json().data;
    expect(d.template_id).toBe('tpl-full-strength');
    expect(d.days.length).toBe(3);
    expect(d.source).toBe('template');
  });
  it('drops exercises that need missing equipment, warns', async () => {
    const u = await makeUser();
    const r = await gen(u, { goal: 'general', experience: 'beginner', days_per_week: 2, equipment: [] });
    expect(r.statusCode).toBe(200);
    const d = r.json().data;
    expect(d.days.flatMap((x: { exercises: { requiredEquipment: string }[] }) => x.exercises).every((e: { requiredEquipment: string }) => e.requiredEquipment === 'bodyweight')).toBe(true);
  });
  it('422 on invalid input and unsupported day count', async () => {
    const u = await makeUser();
    expect((await gen(u, { goal: 'nope', experience: 'beginner', days_per_week: 3, equipment: [] })).statusCode).toBe(422);
    expect((await gen(u, { goal: 'strength', experience: 'beginner', days_per_week: 9, equipment: [] })).statusCode).toBe(422);
  });
  it('requires auth', async () => {
    const r = await app.inject({ method: 'POST', url: '/v1/plans/generate', payload: { goal: 'general', experience: 'beginner', days_per_week: 2, equipment: [] } });
    expect(r.statusCode).toBe(401);
  });
});
