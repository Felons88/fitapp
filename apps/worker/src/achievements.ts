import type { PoolClient } from 'pg';
import { consistency } from '@repsense/domain';
import type { Consumer, OutboxEvent } from './outbox.js';

async function unlock(c: PoolClient, ownerId: string, code: string, when: Date) {
  const r = await c.query('insert into public.user_achievements (owner_id, code, earned_at) values ($1,$2,$3) on conflict do nothing', [ownerId, code, when]);
  if (r.rowCount) {
    await c.query('insert into public.outbox_events (event_type, aggregate_id, aggregate_version, payload) values ($1,$2,1,$3)', ['achievement.earned', ownerId, JSON.stringify({ code })]);
  }
}

/**
 * F41: deterministic unlock rules evaluated server-side on set.confirmed / workout.completed.
 * Every rule is recomputed from data; nothing trusts client state.
 */
export async function evaluateAchievements(ownerId: string, c: PoolClient) {
  const now = new Date();
  const counts = (await c.query(
    `select
       (select count(*) from public.workout_sets s where s.owner_id = $1)::int as sets,
       (select count(*) from public.workout_sessions w where w.owner_id = $1 and w.status = 'completed')::int as done,
       (select count(*)::int from (select distinct e.exercise_id from public.personal_records() e) x) as prs,
       (select coalesce(sum(public.weight_kg(weight, unit) * reps), 0)::float from public.workout_sets s where s.owner_id = $1) as volume`,
    [ownerId],
  )).rows[0]!;

  if (counts.sets >= 1) await unlock(c, ownerId, 'first_workout', now);
  if (counts.done >= 10) await unlock(c, ownerId, 'ten_workouts', now);
  if (counts.prs >= 1) await unlock(c, ownerId, 'first_pr', now);
  if (counts.volume >= 10000) await unlock(c, ownerId, 'volume_10t', now);

  const dates = (await c.query("select started_at from public.workout_sessions where owner_id = $1 and status in ('completed','active')", [ownerId])).rows.map((r) => r.started_at as string);
  const tz = ((await c.query("select detail->>'tz' from public.audit_log where action = 'user.tz' and actor_id = $1 order by created_at desc limit 1", [ownerId])).rows[0]?.tz) ?? 'UTC';
  const target = 2;
  if (consistency({ completedAt: dates, timeZone: tz, weeklyTarget: target, today: now, weeks: 12 }).streakWeeks >= 3) {
    await unlock(c, ownerId, 'three_week_streak', now);
  }
}

const handler = (ev: OutboxEvent, c: PoolClient) => evaluateAchievements(String(ev.payload.owner_id), c);

export const achievementConsumers: Consumer[] = [
  { name: 'achievements.set', eventType: 'set.confirmed', handle: async (ev, c) => { const r = await c.query('select owner_id from public.workout_sessions where id = $1', [ev.payload.workout_id]); if (r.rows[0]) await evaluateAchievements(r.rows[0].owner_id, c); } },
  { name: 'achievements.workout', eventType: 'workout.completed', handle: handler },
  { name: 'achievements.cascade', eventType: 'achievement.earned', handle: async () => { /* notification hook point; intentionally no-op until F44 */ } },
];
