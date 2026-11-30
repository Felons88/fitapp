import type { FastifyInstance, FastifyRequest } from 'fastify';
import type { Pool, PoolClient } from 'pg';
import type { z } from 'zod';
import { ExerciseQuery, RecordConsent, RequestDeletion } from '@repsense/contracts';
import { withUser } from './db.js';
import { HttpError } from './errors.js';

export type Ctx = {
  app: FastifyInstance;
  pool: Pool;
  authenticate: (req: FastifyRequest) => Promise<string>;
  recentAuthAgeSeconds: (req: FastifyRequest) => Promise<number>;
  mutate: (req: FastifyRequest, run: (c: PoolClient, userId: string) => Promise<{ status: number; body: unknown }>) => Promise<{ status: number; body: unknown }>;
  wrap: (req: FastifyRequest, data: unknown, version: number) => unknown;
  idemKey: (req: FastifyRequest) => string;
  parse: <T extends z.ZodType>(schema: T, value: unknown) => z.infer<T>;
};

const iso = (d: Date | string | null) => (d === null ? null : new Date(d).toISOString());
const REAUTH_WINDOW_SECONDS = 15 * 60;

export function registerExtraRoutes({ app, pool, authenticate, recentAuthAgeSeconds, mutate, wrap, idemKey, parse }: Ctx) {
  const noStore = (reply: { header: (k: string, v: string) => unknown }) => reply.header('cache-control', 'no-store');

  app.get('/v1/exercises', async (req) => {
    const userId = await authenticate(req);
    const q = parse(ExerciseQuery, req.query);
    const rows = await withUser(pool, userId, async (c) => {
      const r = await c.query(
        `select e.*, coalesce(json_agg(json_build_object('muscle', m.muscle, 'role', m.role)) filter (where m.muscle is not null), '[]') as muscles
           from public.exercises e left join public.exercise_muscles m on m.exercise_id = e.id
          where ($1::text is null or e.name ilike '%' || $1 || '%')
            and ($2::text is null or $2 = any(e.equipment))
            and ($3::text is null or e.difficulty = $3)
          group by e.id order by e.name limit $4`,
        [q.q ?? null, q.equipment ?? null, q.difficulty ?? null, q.limit],
      );
      return r.rows;
    });
    const data = rows.map((r) => ({ id: r.id, slug: r.slug, name: r.name, pattern: r.pattern, equipment: r.equipment, difficulty: r.difficulty, instructions: r.instructions, camera_tracking_status: r.camera_tracking_status, muscles: r.muscles }));
    return wrap(req, data, 0);
  });

  app.get('/v1/workouts', async (req) => {
    const userId = await authenticate(req);
    const rows = await withUser(pool, userId, (c) => c.query('select * from public.workout_sessions order by started_at desc limit 100').then((r) => r.rows));
    return wrap(req, rows.map((r) => ({ id: r.id, owner_id: r.owner_id, title: r.title, status: r.status, started_at: iso(r.started_at), ended_at: iso(r.ended_at), version: r.version })), 0);
  });

  app.get('/v1/workouts/:id', async (req) => {
    const userId = await authenticate(req);
    const { id } = req.params as { id: string };
    if (!/^[0-9a-f-]{36}$/i.test(id)) throw new HttpError(422, 'validation_failed', 'Invalid id');
    const out = await withUser(pool, userId, async (c) => {
      const w = await c.query('select * from public.workout_sessions where id = $1', [id]);
      if (!w.rows[0]) throw new HttpError(404, 'not_found', 'Resource not found');
      const s = await c.query('select * from public.workout_sets where workout_id = $1 order by exercise_id, set_index', [id]);
      return { w: w.rows[0], sets: s.rows };
    });
    const { w, sets } = out;
    return wrap(req, {
      id: w.id, owner_id: w.owner_id, title: w.title, status: w.status, started_at: iso(w.started_at), ended_at: iso(w.ended_at), version: w.version,
      sets: sets.map((s) => ({ id: s.id, workout_id: s.workout_id, exercise_id: s.exercise_id, set_index: s.set_index, reps: s.reps, weight: s.weight === null ? null : Number(s.weight), unit: s.unit, rpe: s.rpe === null ? null : Number(s.rpe), source: s.source, version: s.version })),
    }, w.version);
  });

  app.get('/v1/me/entitlement', async (req) => {
    const userId = await authenticate(req);
    const view = await withUser(pool, userId, async (c) => {
      const e = (await c.query('select tier, source, expires_at from public.entitlements where expires_at is null or expires_at > now()')).rows[0];
      const tier: string = e?.tier ?? 'free';
      const limits = Object.fromEntries((await c.query('select meter, monthly_limit from public.tier_limits where tier = $1', [tier])).rows.map((r) => [r.meter, r.monthly_limit]));
      const period = new Date().toISOString().slice(0, 7);
      const used = Object.fromEntries((await c.query('select meter, used + reserved as n from public.usage_ledger where period = $1', [period])).rows.map((r) => [r.meter, r.n]));
      return { tier, source: e?.source ?? 'default', expires_at: e?.expires_at ? iso(e.expires_at) : null, limits, used, period };
    });
    return wrap(req, view, 0);
  });

  app.get('/v1/privacy/consents', async (req) => {
    const userId = await authenticate(req);
    const rows = await withUser(pool, userId, (c) =>
      c.query('select distinct on (purpose) purpose, granted, policy_version, created_at from public.consent_events order by purpose, created_at desc').then((r) => r.rows));
    return wrap(req, rows.map((r) => ({ purpose: r.purpose, granted: r.granted, policy_version: r.policy_version, recorded_at: iso(r.created_at) })), 0);
  });

  app.post('/v1/privacy/consents', async (req, reply) => {
    const b = parse(RecordConsent, req.body);
    const out = await mutate(req, async (c, userId) => {
      const { rows } = await c.query('insert into public.consent_events (owner_id, purpose, granted, policy_version, client_operation_id) values ($1,$2,$3,$4,$5) returning *', [userId, b.purpose, b.granted, b.policy_version, idemKey(req)]);
      return { status: 201, body: wrap(req, { purpose: rows[0].purpose, granted: rows[0].granted, policy_version: rows[0].policy_version, recorded_at: iso(rows[0].created_at) }, 1) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/privacy/export', async (req, reply) => {
    const userId = await authenticate(req);
    const data = await withUser(pool, userId, async (c) => {
      const q = (sql: string) => c.query(sql).then((r) => r.rows);
      return {
        exported_at: new Date().toISOString(),
        profile: await q('select * from public.profiles'),
        workouts: await q('select * from public.workout_sessions order by started_at'),
        sets: await q('select * from public.workout_sets order by performed_at'),
        rep_events: await q('select * from public.rep_events order by created_at'),
        consents: await q('select purpose, granted, policy_version, created_at from public.consent_events order by created_at'),
        entitlement: await q('select tier, source, expires_at from public.entitlements'),
        usage: await q('select meter, period, used from public.usage_ledger'),
        routines: await q('select * from public.routines'),
        routine_exercises: await q('select * from public.routine_exercises'),
        plans: await q('select * from public.plans'),
        plan_days: await q('select * from public.plan_days'),
        plan_exercises: await q('select * from public.plan_exercises'),
        plan_exercise_substitutions: await q('select * from public.plan_exercise_substitutions'),
        program_enrollments: await q('select * from public.program_enrollments'),
        journal_entries: await q('select * from public.journal_entries order by local_date'),
        assessment_results: await q('select * from public.assessment_results order by local_date'),
        body_measurements: await q('select * from public.body_measurements'),
        progress_photos: await q('select id, taken_on, storage_key, status, width, height, caption, version from public.progress_photos'),
        recovery_checkins: await q('select * from public.recovery_checkins order by local_date'),
        nutrition_targets: await q('select * from public.nutrition_targets'),
        food_entries: await q('select * from public.food_entries'),
        water_entries: await q('select * from public.water_entries'),
        pose_sessions: await q('select * from public.pose_sessions'),
        pose_events: await q('select * from public.pose_events'),
        sync_operations: await q('select * from public.sync_operations'),
        coach_memory: await q('select * from public.coach_memory'),
        weekly_reports: await q('select * from public.weekly_reports'),
        notification_preferences: await q('select * from public.notification_preferences'),
        scheduled_notifications: await q('select * from public.scheduled_notifications'),
        notification_sends: await q('select * from public.notification_sends'),
        device_tokens: await q('select id, platform, created_at from public.device_tokens'),
        equipment_scans: await q('select * from public.equipment_scans'),
        video_reviews: await q('select * from public.video_reviews'),
        scheduled_sessions: await q('select * from public.scheduled_sessions'),
        friendship_pairs: await q('select * from public.friendship_pairs'),
        challenge_members: await q('select * from public.challenge_members'),
        user_achievements: await q('select * from public.user_achievements'),
        trainer_clients: await q('select * from public.trainer_clients'),
        deletion_requests: await q('select id, status, requested_at, completed_at from public.deletion_requests'),
      };
    });
    noStore(reply);
    reply.header('content-disposition', 'attachment; filename="repsense-export.json"');
    return wrap(req, data, 0);
  });

  app.post('/v1/privacy/deletions', async (req, reply) => {
    parse(RequestDeletion, req.body);
    if ((await recentAuthAgeSeconds(req)) > REAUTH_WINDOW_SECONDS) {
      throw new HttpError(401, 'unauthenticated', 'Recent sign-in required for account deletion');
    }
    const out = await mutate(req, async (c, userId) => {
      const { rows } = await c.query("insert into public.deletion_requests (owner_id, client_operation_id) values ($1,$2) returning id, status, requested_at, completed_at", [userId, idemKey(req)]);
      const r = rows[0];
      return { status: 202, body: wrap(req, { id: r.id, status: r.status, requested_at: iso(r.requested_at), completed_at: null }, 1) };
    });
    return reply.status(out.status).send(out.body);
  });

  // F41: read-only achievements (unlocking happens only in the worker on outbox events).
  app.get('/v1/achievements', async (req) => {
    const userId = await authenticate(req);
    const r = await withUser(pool, userId, async (c) => ({
      earned: (await c.query('select code, earned_at from public.user_achievements order by earned_at')).rows,
      available: (await c.query('select code, name, description, category from public.achievements where published order by code')).rows,
    }));
    return wrap(req, r, 0);
  });
}