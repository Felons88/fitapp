import { execSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import pg from 'pg';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { achievementConsumers } from '../src/achievements.js';
import { runOnce } from '../src/outbox.js';

const status = JSON.parse(execSync('supabase status -o json', { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }));
const pool = new pg.Pool({ connectionString: status.DB_URL });
const uid = () => randomUUID();
const svc = async () => { (await pool.connect()).release(); };
const admin = { apikey: status.SECRET_KEY as string, authorization: `Bearer ${status.SERVICE_ROLE_KEY}`, 'content-type': 'application/json' };
async function user() {
  const email = `w${randomUUID()}@t.local`;
  return ((await (await fetch(`${status.API_URL}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password: randomUUID(), email_confirm: true }) })).json()) as { id: string }).id;
}

const EX = randomUUID();
async function work(u: string, startedDaysAgo: number) {
  await pool.query("insert into public.workout_sessions (id, owner_id, title, status, started_at, client_operation_id) values ($1,$2,'w','completed',$3,$4)", [uid(), u, new Date(Date.now() - startedDaysAgo * 86400e3), uid()]);
}
async function sets(u: string, n: number, kg = 100, reps = 10) {
  const w = uid();
  await pool.query("insert into public.workout_sessions (id, owner_id, title, status, started_at, client_operation_id) values ($1,$2,'w','active',now(),$3)", [w, u, uid()]);
  for (let i = 0; i < n; i++) await pool.query('insert into public.workout_sets (id, owner_id, workout_id, exercise_id, set_index, reps, weight, unit, source, performed_at, client_operation_id) values ($1,$2,$3,$4,$5,$6,$7,$8,$9,now(),$10)', [uid(), u, w, EX, i, reps, kg, 'kg', 'manual', uid()]);
}
const earned = (u: string) => pool.query('select code from public.user_achievements where owner_id = $1 order by code', [u]).then((r) => r.rows.map((x) => x.code));

beforeAll(async () => {
  await svc();
  await pool.query("insert into public.exercises (id, slug, name, pattern, difficulty, status) values ($1,$2,'Test','squat','beginner','published')", [EX, `t-${EX}`]);
});
afterAll(() => pool.end());

describe('F41 achievement engine (worker, outbox-driven)', () => {
  it('unlocks first_workout via the set.confirmed event, idempotently', async () => {
    const uidA = await user();
    await sets(uidA, 1);
    // the outbox trigger already emitted set.confirmed; run the real consumer path
    await runOnce(pool, achievementConsumers);
    expect(await earned(uidA)).toEqual(['first_pr', 'first_workout']); // a first recorded set is a PR by definition
    // replay must not duplicate (PK idempotent + earned_at kept)
    await runOnce(pool, achievementConsumers);
    expect(await earned(uidA)).toEqual(['first_pr', 'first_workout']); // a first recorded set is a PR by definition
  });

  it('unlocks volume and workout-count rules from real data only', async () => {
    const u = await user();
    await sets(u, 2, 500, 10); // 10,000 kg volume
    for (let i = 0; i < 10; i++) await work(u, i);
    await runOnce(pool, achievementConsumers);
    expect(await earned(u)).toEqual(expect.arrayContaining(['first_workout', 'ten_workouts', 'volume_10t']));
    // first_pr: record exists via reps-based PR (any row satisfies it)
    expect(await earned(u)).toContain('first_pr');
  });

  it('does not award the streak badge below three consecutive on-target weeks', async () => {
    const u = await user();
    await work(u, 1); await work(u, 3); // only this week on target
    await sets(u, 1);
    await runOnce(pool, achievementConsumers);
    expect(await earned(u)).not.toContain('three_week_streak');
  });

  it('emits achievement.earned events for downstream notification consumers', async () => {
    const n = (await pool.query("select count(*)::int c from public.outbox_events where event_type = 'achievement.earned'")).rows[0].c;
    expect(n).toBeGreaterThan(0);
    // consumed by the cascade consumer (no-op hook for F44), not dead-lettered
    const r = await runOnce(pool, achievementConsumers);
    expect(r.deadLettered).toBe(0);
  });
});
