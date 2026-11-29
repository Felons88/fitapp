import { z } from 'zod';
import { GenerateWeeklyReport, WeekStart, WeeklyReportQuery } from '@repsense/contracts';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

const Params = z.object({ weekStart: WeekStart });
const iso = (d: Date | string | null) => (d === null ? null : new Date(d).toISOString());
type Row = Record<string, any>;

const reportOut = (r: Row) => ({
  id: r.id,
  owner_id: r.owner_id,
  week_start: r.week_start, // selected as ::text, already YYYY-MM-DD
  metrics: r.metrics,
  narrative: r.narrative ?? null, // null = metrics-only; no fabricated narrative
  source: r.source,
  generated_at: iso(r.generated_at),
  version: r.version,
});

export function registerReportsRoutes({ app, pool, authenticate, mutate, wrap, parse }: Ctx) {
  // F29: list own weekly reports, newest week first.
  app.get('/v1/reports/weekly', async (req) => {
    const userId = await authenticate(req);
    const q = parse(WeeklyReportQuery, req.query);
    const rows = await withUser(pool, userId, (c) =>
      c.query(
        `select id, owner_id, week_start::text, metrics, narrative, source, generated_at, version
           from public.weekly_reports order by week_start desc limit $1 offset $2`,
        [q.limit, q.offset],
      ).then((r) => r.rows as Row[]),
    );
    return wrap(req, rows.map(reportOut), 0);
  });

  // Single report; the param is normalized to its ISO week Monday so any date
  // inside the week resolves the same row.
  app.get('/v1/reports/weekly/:weekStart', async (req) => {
    const userId = await authenticate(req);
    const { weekStart } = parse(Params, req.params);
    const row = await withUser(pool, userId, async (c) => {
      const r = await c.query(
        `select id, owner_id, week_start::text, metrics, narrative, source, generated_at, version
           from public.weekly_reports where week_start = date_trunc('week', $1::date)::date`,
        [weekStart],
      );
      if (!r.rows[0]) throw new HttpError(404, 'not_found', 'Resource not found');
      return r.rows[0] as Row;
    });
    return wrap(req, reportOut(row), row.version);
  });

  // Manual trigger: deterministic generation for the last completed ISO week
  // (or an explicit completed week). No AI credentials in this environment —
  // narrative stays null rather than fabricating text.
  app.post('/v1/reports/weekly/generate', async (req, reply) => {
    const b = parse(GenerateWeeklyReport, req.body ?? {});
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query(
        `select id, owner_id, week_start::text, metrics, narrative, source, generated_at, version
           from public.generate_weekly_report(auth.uid(), coalesce($1::date, date_trunc('week', now() at time zone 'utc')::date - 7))`,
        [b.week_start ?? null],
      );
      return { status: 200, body: wrap(req, reportOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });
}
