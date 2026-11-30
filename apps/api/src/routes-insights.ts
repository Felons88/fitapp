import { z } from 'zod';
import { analyzeTempo, consistency, muscleRecoveryMap, progressionSeries, recommendProgression, recommendRest, recoveryWorkout, weeklyVolume, type ConfirmedSet } from '@repsense/domain';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

const SuggestBody = z.object({ exercise_id: z.string().uuid(), rep_min: z.number().int().min(1).max(100), rep_max: z.number().int().min(1).max(100), pain_reported: z.boolean().default(false) }).strict().refine((v) => v.rep_max >= v.rep_min, { message: 'rep_max must be >= rep_min', path: ['rep_max'] });
const RestBody = z.object({ goal: z.enum(['strength', 'hypertrophy', 'fat_loss', 'general']), rpe: z.number().min(1).max(10).optional(), exercise_id: z.string().uuid().optional() }).strict();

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

  // F08: deterministic rest recommendation. When exercise_id is given the
  // server supplies is_compound from the muscle map (≥2 muscles = compound);
  // advice is advisory only — the client drives the timer.
  app.post('/v1/rest/suggest', async (req) => {
    const userId = await authenticate(req);
    const b = parse(RestBody, req.body);
    const compound = b.exercise_id === undefined ? undefined : await withUser(pool, userId, async (c) => {
      const n = (await c.query('select count(*)::int n from public.exercise_muscles where exercise_id = $1', [b.exercise_id])).rows[0]?.n ?? 0;
      return n >= 2;
    });
    return wrap(req, recommendRest({ goal: b.goal, rpe: b.rpe, isCompound: compound }), 0);
  });

  // F37: estimated per-muscle readiness from the caller's last 7 days of load + latest check-in.
  app.get('/v1/recovery/map', async (req) => {
    const userId = await authenticate(req);
    const d = await withUser(pool, userId, async (c) => ({
      loads: (await c.query(
        `select em.muscle, count(*)::int sets, extract(epoch from now() - max(ws.performed_at))/3600.0 as hours_ago
           from public.workout_sets ws join public.exercise_muscles em on em.exercise_id = ws.exercise_id
          where ws.performed_at > now() - interval '7 days' and em.role in ('primary','secondary')
          group by em.muscle`,
      )).rows,
      soreness: (await c.query('select soreness from public.recovery_checkins order by local_date desc limit 1')).rows[0]?.soreness ?? null,
    }));
    const map = muscleRecoveryMap({
      loads: d.loads.map((l) => ({ muscle: l.muscle, sets: l.sets, hoursAgo: Number(l.hours_ago) })),
      soreness: d.soreness === null ? null : Number(d.soreness),
    });
    return wrap(req, map, 0);
  });

  // F40: deterministic recovery-workout — picks published exercises whose
  // primary muscles are not fatigued (per the F37 map). Advisory only.
  app.get('/v1/recovery/workout', async (req) => {
    const userId = await authenticate(req);
    const d = await withUser(pool, userId, async (c) => ({
      loads: (await c.query(
        `select em.muscle, count(*)::int sets, extract(epoch from now() - max(ws.performed_at))/3600.0 as hours_ago
           from public.workout_sets ws join public.exercise_muscles em on em.exercise_id = ws.exercise_id
          where ws.performed_at > now() - interval '7 days' and em.role in ('primary','secondary')
          group by em.muscle`,
      )).rows,
      soreness: (await c.query('select soreness from public.recovery_checkins order by local_date desc limit 1')).rows[0]?.soreness ?? null,
      catalog: (await c.query(
        `select e.id, e.name, e.difficulty, em.muscle, em.role
           from public.exercises e join public.exercise_muscles em on em.exercise_id = e.id
          where e.status = 'published' order by e.name`,
      )).rows,
    }));
    const map = muscleRecoveryMap({
      loads: d.loads.map((l) => ({ muscle: l.muscle, sets: l.sets, hoursAgo: Number(l.hours_ago) })),
      soreness: d.soreness === null ? null : Number(d.soreness),
    });
    const byId = new Map<string, { id: string; name: string; difficulty?: string; muscles: { muscle: string; role: 'primary' | 'secondary' }[] }>();
    for (const r of d.catalog as { id: string; name: string; difficulty: string; muscle: string; role: 'primary' | 'secondary' }[]) {
      const e = byId.get(r.id) ?? { id: r.id, name: r.name, difficulty: r.difficulty, muscles: [] };
      e.muscles.push({ muscle: r.muscle, role: r.role });
      byId.set(r.id, e);
    }
    const rec = recoveryWorkout(map, [...byId.values()] as Parameters<typeof recoveryWorkout>[1]);
    return wrap(req, { ...rec, disclaimer: map.disclaimer }, 0);
  });
  // F23: per-exercise e1RM progression series from the caller's confirmed sets.
  app.get('/v1/analytics/progression', async (req) => {
    const userId = await authenticate(req);
    const q = req.query as { exercise_id?: string };
    if (!q.exercise_id || !/^[0-9a-f-]{36}$/i.test(q.exercise_id)) throw new HttpError(422, 'validation_failed', 'exercise_id (uuid) is required', [{ field: 'exercise_id', message: 'must be a uuid' }]);
    const sets = await withUser(pool, userId, (c) =>
      c.query(`select exercise_id, performed_at, reps, weight, unit from public.workout_sets where exercise_id = $1 order by performed_at limit 2000`, [q.exercise_id])
        .then((r) => r.rows.map((x) => ({ exerciseId: x.exercise_id, performedAt: new Date(x.performed_at).toISOString(), reps: x.reps, weight: x.weight === null ? null : Number(x.weight), unit: x.unit }) as ConfirmedSet)));
    return wrap(req, { exercise_id: q.exercise_id, points: progressionSeries(sets, q.exercise_id), unit: 'kg' }, 0);
  });

  // F24: weekly volume buckets per exercise, kg-normalized.
  app.get('/v1/analytics/volume', async (req) => {
    const userId = await authenticate(req);
    const q = req.query as { exercise_id?: string };
    const params: unknown[] = [];
    let where = '';
    if (q.exercise_id) {
      if (!/^[0-9a-f-]{36}$/i.test(q.exercise_id)) throw new HttpError(422, 'validation_failed', 'exercise_id must be a uuid', [{ field: 'exercise_id', message: 'must be a uuid' }]);
      where = 'where exercise_id = $1'; params.push(q.exercise_id);
    }
    const sets = await withUser(pool, userId, (c) =>
      c.query(`select exercise_id, performed_at, reps, weight, unit from public.workout_sets ${where} order by performed_at limit 5000`, params)
        .then((r) => r.rows.map((x) => ({ exerciseId: x.exercise_id, performedAt: new Date(x.performed_at).toISOString(), reps: x.reps, weight: x.weight === null ? null : Number(x.weight), unit: x.unit }) as ConfirmedSet)));
    return wrap(req, { weeks: weeklyVolume(sets), unit: 'kg' }, 0);
  });

  // F06: rep-cycle tempo from the caller's counted rep_events (camera/voice).
  // Rep-to-rep cycle time only — no eccentric/concentric phase split is claimed
  // because the server does not store pose streams. Provisional thresholds.
  app.get('/v1/analytics/tempo', async (req) => {
    const userId = await authenticate(req);
    const q = req.query as { exercise_id?: string };
    if (!q.exercise_id || !/^[0-9a-f-]{36}$/i.test(q.exercise_id)) throw new HttpError(422, 'validation_failed', 'exercise_id (uuid) is required', [{ field: 'exercise_id', message: 'must be a uuid' }]);
    const sets = await withUser(pool, userId, (c) =>
      c.query(
        `select re.set_id, re.at_ms, re.confidence
           from public.rep_events re join public.workout_sets ws on ws.id = re.set_id
          where ws.exercise_id = $1 order by ws.performed_at desc, re.set_id, re.seq limit 20000`,
        [q.exercise_id],
      ).then((r) => {
        const bySet = new Map<string, { atMs: number; confidence: number | null }[]>();
        for (const row of r.rows) {
          const reps = bySet.get(row.set_id) ?? [];
          reps.push({ atMs: Number(row.at_ms), confidence: row.confidence === null ? null : Number(row.confidence) });
          bySet.set(row.set_id, reps);
        }
        return [...bySet.values()].map((reps) => ({ reps }));
      }));
    return wrap(req, { exercise_id: q.exercise_id, ...analyzeTempo(sets) }, 0);
  });

  // F14: muscle anatomy map data — distinct muscles + published exercises per muscle.
  app.get('/v1/muscles', async (req) => {
    const userId = await authenticate(req);
    const rows = await withUser(pool, userId, (c) =>
      c.query(`select em.muscle, em.role, count(*)::int exercises
                 from public.exercise_muscles em join public.exercises e on e.id = em.exercise_id and e.status = 'published'
                group by em.muscle, em.role order by em.muscle, em.role`).then((r) => r.rows));
    return wrap(req, { muscles: rows }, 0);
  });

  app.get('/v1/muscles/:m/exercises', async (req) => {
    const userId = await authenticate(req);
    const m = (req.params as { m: string }).m;
    if (!/^[a-z_]{2,40}$/.test(m)) throw new HttpError(422, 'validation_failed', 'Invalid muscle name', [{ field: 'm', message: 'lowercase muscle slug' }]);
    const rows = await withUser(pool, userId, (c) =>
      c.query(`select e.id, e.slug, e.name, e.pattern, e.difficulty, em.role
                 from public.exercise_muscles em join public.exercises e on e.id = em.exercise_id and e.status = 'published'
                where em.muscle = $1 order by em.role = 'primary' desc, e.name`, [m]).then((r) => r.rows));
    return wrap(req, { muscle: m, exercises: rows }, 0);
  });
}
