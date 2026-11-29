import { z } from 'zod';
import { consistency, recommendProgression } from '@repsense/domain';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

const SuggestBody = z.object({ exercise_id: z.string().uuid(), rep_min: z.number().int().min(1).max(100), rep_max: z.number().int().min(1).max(100), pain_reported: z.boolean().default(false) }).strict().refine((v) => v.rep_max >= v.rep_min, { message: 'rep_max must be >= rep_min', path: ['rep_max'] });

export function registerInsightRoutes({ app, pool, authenticate, wrap, parse }: Ctx) {
  // F42: consistency + streak from completed workouts in the caller's timezone.
  app.get('/v1/streak', async (req) => {
    const userId = await authenticate(req);
    const q = req.query as { tz?: string; target?: string };
    const tz = q.tz ?? 'UTC';
    try { new Intl.DateTimeFormat('en', { timeZone: tz }); } catch { throw new HttpError(422, 'validation_failed', 'Invalid timezone', [{ field: 'tz', message: 'unknown IANA timezone' }]); }
    const target = Math.min(Math.max(Number(q.target ?? 3) || 3, 1), 7);
    const dates = await withUser(pool, userId, (c) => c.query("select started_at from public.workout_sessions where status in ('completed','active') order by started_at desc limit 1500").then((r) => r.rows.map((x) => x.started_at as string)));
    return wrap(req, consistency({ completedAt: dates, timeZone: tz, weeklyTarget: target, today: new Date(), weeks: 12 }), 0);
  });

  // F17: bounded suggestion from the user's own logged sets; advisory only, never applied automatically.
  app.post('/v1/progression/suggest', async (req) => {
    const userId = await authenticate(req);
    const b = parse(SuggestBody, req.body);
    const history = await withUser(pool, userId, (c) =>
      c.query(
        `select workout_id as session, reps, rpe, public.weight_kg(weight, unit) as kg, performed_at
           from public.workout_sets where exercise_id = $1 order by performed_at desc limit 40`,
        [b.exercise_id],
      ).then((r) => r.rows),
    );
    const rec = recommendProgression(
      history.map((s) => ({ sessionId: s.session, weightKg: s.kg === null ? null : Number(s.kg), reps: s.reps, rpe: s.rpe === null ? null : Number(s.rpe) })),
      { repMin: b.rep_min, repMax: b.rep_max },
      { painReported: b.pain_reported },
    );
    return wrap(req, { ...rec, disclaimer: 'Advisory only. No change is applied without your confirmation.' }, 0);
  });
}
