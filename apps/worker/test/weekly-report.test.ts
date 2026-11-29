import { execSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import pg from 'pg';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runOnce } from '../src/outbox.js';
import { generateWeeklyReports, lastCompletedWeekStart, weeklyReportConsumers } from '../src/weekly-report.js';

const status = JSON.parse(execSync('supabase status -o json', { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }));
const pool = new pg.Pool({ connectionString: status.DB_URL });
const uid = () => randomUUID();
const admin = { apikey: status.SECRET_KEY as string, authorization: `Bearer ${status.SERVICE_ROLE_KEY}`, 'content-type': 'application/json' };
async function user() {
  const email = `wr${randomUUID()}@t.local`;
  return ((await (await fetch(`${status.API_URL}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email, password: randomUUID(), email_confirm: true }) })).json()) as { id: string }).id;
}

const EX = randomUUID();
const weekStart = lastCompletedWeekStart();
const inWeek = `${weekStart}T10:00:00.000Z`;
async function workoutInWeek(u: string, sets = 1, kg = 100, reps = 10) {
  const w = uid();
  await pool.query("insert into public.workout_sessions (id, owner_id, title, status, started_at, ended_at, client_operation_id) values ($1,$2,'w','completed',$3,$4,$5)", [w, u, inWeek, `${weekStart}T11:00:00.000Z`, uid()]);
  for (let i = 0; i < sets; i++) {
    await pool.query('insert into public.workout_sets (id, owner_id, workout_id, exercise_id, set_index, reps, weight, unit, source, performed_at, client_operation_id) values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)', [uid(), u, w, EX, i, reps, kg, 'kg', 'manual', inWeek, uid()]);
  }
}
const report = (u: string) => pool.query('select *, week_start::text as ws from public.weekly_reports where owner_id = $1 and week_start = $2', [u, weekStart]).then((r) => r.rows[0]);

beforeAll(async () => {
  (await pool.connect()).release();
  await pool.query("insert into public.exercises (id, slug, name, pattern, difficulty, status) values ($1,$2,'Test','squat','beginner','published')", [EX, `wr-${EX}`]);
});
afterAll(() => pool.end());

describe('F29 weekly report generation (worker)', () => {
  it('generates deterministic metrics-only reports for every active owner, idempotently', async () => {
    const u = await user();
    await workoutInWeek(u, 2, 100, 10); // 2 sets x 10 reps x 100kg = 2000kg

    const run = await generateWeeklyReports(pool, { weekStart });
    expect(run.generated).toBeGreaterThanOrEqual(1);

    const r = await report(u);
    expect(r.ws).toBe(weekStart);
    expect(r.source).toBe('deterministic');
    expect(r.narrative).toBeNull(); // no AI credentials -> metrics only, nothing fabricated
    expect(r.metrics).toMatchObject({ workouts: 1, sets: 2, reps: 20, volume_kg: 2000, streak_weeks: 1, pr_count: 1 });
    expect(r.metrics.top_exercises[0]).toMatchObject({ exercise_id: EX, name: 'Test', sets: 2 });

    // idempotent replay: re-running the same week overwrites, never duplicates
    const again = await generateWeeklyReports(pool, { weekStart });
    expect(again.generated).toBeGreaterThanOrEqual(1);
    const n = (await pool.query('select count(*)::int n from public.weekly_reports where owner_id = $1 and week_start = $2', [u, weekStart])).rows[0].n;
    expect(n).toBe(1);
    expect((await report(u)).metrics.volume_kg).toBe(2000);
  });

  it('skips owners with no completed workout in the week', async () => {
    const idle = await user();
    const before = (await pool.query('select count(*)::int n from public.weekly_reports where owner_id = $1', [idle])).rows[0].n;
    await generateWeeklyReports(pool, { weekStart });
    const after = (await pool.query('select count(*)::int n from public.weekly_reports where owner_id = $1', [idle])).rows[0].n;
    expect(after).toBe(before); // no row minted for an inactive owner
  });

  it('emits report.weekly_ready consumed without dead-lettering', async () => {
    const u = await user();
    await workoutInWeek(u, 1, 80, 5);
    await generateWeeklyReports(pool, { weekStart });
    const emitted = (await pool.query("select count(*)::int n from public.outbox_events where event_type = 'report.weekly_ready' and payload->>'owner_id' = $1", [u])).rows[0].n;
    expect(emitted).toBeGreaterThanOrEqual(1);

    const r = await runOnce(pool, weeklyReportConsumers);
    expect(r.deadLettered).toBe(0);
    expect(r.processed).toBeGreaterThanOrEqual(1);
  });
});
