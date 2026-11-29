import type { Pool } from 'pg';
import type { Consumer } from './outbox.js';

/**
 * F29 weekly reports: deterministic generation for every owner with >=1
 * completed workout in the target ISO week (default: last completed UTC week).
 * Idempotent — the same week re-run overwrites metrics via upsert and re-emits
 * report.weekly_ready. No AI credentials in this environment, so narrative is
 * always null and source='deterministic': honest metrics-only reports.
 */

/** UTC Monday of the last fully completed ISO week, as YYYY-MM-DD. */
export const lastCompletedWeekStart = (now: Date = new Date()): string => {
  const d = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  d.setUTCDate(d.getUTCDate() - ((d.getUTCDay() + 6) % 7) - 7);
  return d.toISOString().slice(0, 10);
};

export type WeeklyReportRun = { week_start: string; generated: number };

export async function generateWeeklyReports(pool: Pool, opts: { weekStart?: string; limit?: number } = {}): Promise<WeeklyReportRun> {
  const weekStart = opts.weekStart ?? lastCompletedWeekStart();
  const { rows: owners } = await pool.query<{ owner_id: string }>(
    `select distinct owner_id from public.workout_sessions
      where status = 'completed' and started_at >= $1::date and started_at < ($1::date + 7)
      order by owner_id limit $2`,
    [weekStart, opts.limit ?? 500],
  );
  for (const { owner_id } of owners) {
    // security definer: worker runs without JWT claims, so it may target any owner
    await pool.query('select public.generate_weekly_report($1, $2::date)', [owner_id, weekStart]);
  }
  return { week_start: weekStart, generated: owners.length };
}

/**
 * 'report.weekly_ready' is emitted by generate_weekly_report inside the same
 * transaction as the upsert. This consumer is the F44 notification hook point —
 * intentionally a no-op until notification content lands — and it drains the
 * events so they do not pile up dead-lettered.
 */
export const weeklyReportConsumers: Consumer[] = [
  { name: 'reports.weekly_ready', eventType: 'report.weekly_ready', handle: async () => { /* notification hook point; intentionally no-op until F44 */ } },
];
