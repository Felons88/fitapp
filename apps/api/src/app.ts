import { randomUUID } from 'node:crypto';
import Fastify, { type FastifyInstance, type FastifyRequest } from 'fastify';
import helmet from '@fastify/helmet';
import rateLimit from '@fastify/rate-limit';
import type { Pool, PoolClient } from 'pg';
import { z } from 'zod';
import { ConfirmSet, CreateWorkout, IdempotencyKeyHeader, IfMatchHeader, PatchWorkout } from '@repsense/contracts';
import { rateLimiter } from './ratelimit.js';
import type { Verifier } from './auth.js';
import { withUser } from './db.js';
import { HttpError, fromPg } from './errors.js';
import { registerExtraRoutes } from './routes-extra.js';
import { registerPlanRoutes } from './routes-plans.js';
import { registerHealthRoutes } from './routes-health.js';
import { registerInsightRoutes } from './routes-insights.js';
import { registerSocialRoutes } from './routes-social.js';
import { registerTrainingRoutes } from './routes-training.js';
import { registerNotifyRoutes } from './routes-notify.js';
import { registerBodyRoutes } from './routes-body.js';
import { registerCalendarRoutes } from './routes-calendar.js';
import { registerAdminRoutes } from './routes-admin.js';
import { registerGenerateRoutes } from './routes-generate.js';
import { registerMemoryRoutes } from './routes-memory.js';
import { registerReportsRoutes } from './routes-reports.js';
import { registerMealRoutes } from './routes-meals.js';
import { SandboxWearable } from '@repsense/providers';
import type { EquipmentClassifier, FoodLookupProvider, FoodPhotoProvider, VoiceSessionProvider, WearableProvider } from '@repsense/providers';
import { registerEquipmentRoutes } from './routes-equipment.js';
import { registerVoiceRoutes } from './routes-voice.js';
import { registerJournalRoutes } from './routes-journal.js';
import { registerVideoRoutes } from './routes-video.js';
import { registerAssessmentRoutes } from './routes-assessments.js';
import { registerWearableRoutes } from './routes-wearables.js';
import { registerCoachRoutes } from './routes-coach.js';
import { registerSyncRoutes } from './routes-sync.js';
import { registerProgramRoutes } from './routes-programs.js';
import type { Ctx } from './routes-extra.js';
import { claimKey, hashRequest, storeResponse } from './idempotency.js';

export type AppDeps = {
  pool: Pool; verify: Verifier; logLevel?: string; rateLimitMax?: number;
  extend?: (ctx: Ctx) => void;
  providers?: { foodLookup?: FoodLookupProvider; foodPhoto?: FoodPhotoProvider; voice?: VoiceSessionProvider; equipment?: EquipmentClassifier; wearable?: WearableProvider };
};

const Params = z.object({ id: z.string().uuid() });
const iso = (d: Date | string | null) => (d === null ? null : new Date(d).toISOString());
const workoutOut = (r: Record<string, any>) => ({ id: r.id, owner_id: r.owner_id, title: r.title, status: r.status, started_at: iso(r.started_at), ended_at: iso(r.ended_at), version: r.version });
const setOut = (r: Record<string, any>) => ({ id: r.id, workout_id: r.workout_id, exercise_id: r.exercise_id, set_index: r.set_index, reps: r.reps, weight: r.weight === null ? null : Number(r.weight), unit: r.unit, rpe: r.rpe === null ? null : Number(r.rpe), source: r.source, version: r.version });

function parse<T extends z.ZodType>(schema: T, value: unknown): z.infer<T> {
  const r = schema.safeParse(value);
  if (r.success) return r.data;
  throw new HttpError(422, 'validation_failed', 'Invalid request', r.error.issues.map((i) => ({ field: i.path.join('.') || '(root)', message: i.message })));
}

export function buildApp({ pool, verify, logLevel = 'info', rateLimitMax = 300, extend, providers }: AppDeps): FastifyInstance {
  const app = Fastify({
    logger: { level: logLevel, redact: ['req.headers.authorization', 'req.headers.cookie'] },
    genReqId: (req) => (typeof req.headers['x-request-id'] === 'string' && /^[\w-]{8,64}$/.test(req.headers['x-request-id']) ? req.headers['x-request-id'] : randomUUID()),
    bodyLimit: 64 * 1024,
  });

  void app.register(helmet);
  void app.register(rateLimit, { max: rateLimitMax, timeWindow: '1 minute', errorResponseBuilder: (req) => ({ code: 'rate_limited', message: 'Too many requests', request_id: String(req.id), field_errors: [] }) });

  app.addHook('onSend', async (req, reply) => { reply.header('x-request-id', String(req.id)); });

  app.setErrorHandler((err, req, reply) => {
    const http = err instanceof HttpError ? err : fromPg(err);
    if (http) {
      return reply.status(http.status).send({ code: http.code, message: http.message, request_id: String(req.id), field_errors: http.fieldErrors, ...http.extra });
    }
    const status = (err as { statusCode?: number }).statusCode;
    if (status && status >= 400 && status < 500) return reply.status(status).send({ code: 'validation_failed', message: 'Invalid request', request_id: String(req.id), field_errors: [] });
    req.log.error({ err: { name: (err as Error).name, code: (err as { code?: string }).code } }, 'unhandled error');
    return reply.status(503).send({ code: 'unavailable', message: 'Service temporarily unavailable', request_id: String(req.id), field_errors: [] });
  });

  const userLimit = rateLimiter({ windowMs: 60_000, max: 300 }); // per-user on top of the plugin's per-IP limit

  const authenticate = async (req: FastifyRequest): Promise<string> => {
    const h = req.headers.authorization;
    if (!h?.startsWith('Bearer ')) throw new HttpError(401, 'unauthenticated', 'Missing bearer token');
    let uid: string;
    try { uid = (await verify(h.slice(7))).userId; } catch { throw new HttpError(401, 'unauthenticated', 'Invalid or expired token'); }
    userLimit(uid);
    return uid;
  };
  const recentAuthAgeSeconds = async (req: FastifyRequest): Promise<number> => {
    const h = req.headers.authorization;
    if (!h?.startsWith('Bearer ')) throw new HttpError(401, 'unauthenticated', 'Missing bearer token');
    try {
      const { iat } = await verify(h.slice(7));
      return iat === undefined ? Number.POSITIVE_INFINITY : Math.floor(Date.now() / 1000) - iat;
    } catch { throw new HttpError(401, 'unauthenticated', 'Invalid or expired token'); }
  };
  const idemKey = (req: FastifyRequest) => parse(IdempotencyKeyHeader, req.headers['idempotency-key']);

  /** Shared mutation wrapper: auth, Idempotency-Key replay, RLS transaction, stored response. */
  async function mutate(req: FastifyRequest, run: (c: PoolClient, userId: string) => Promise<{ status: number; body: unknown }>) {
    const userId = await authenticate(req);
    const key = idemKey(req);
    const hash = hashRequest(req.method, req.url, req.body);
    return withUser(pool, userId, async (c) => {
      const replay = await claimKey(c, userId, key, req.method, req.url, hash);
      if (replay) return replay;
      const out = await run(c, userId);
      await storeResponse(c, userId, key, out.status, out.body);
      return out;
    });
  }
  const wrap = (req: FastifyRequest, data: unknown, version: number) => ({ data, version, request_id: String(req.id) });

  app.get('/healthz', async () => ({ status: 'ok' }));

  app.post('/v1/workouts', async (req, reply) => {
    const body = parse(CreateWorkout, req.body);
    const out = await mutate(req, async (c, userId) => {
      const { rows } = await c.query(
        `insert into public.workout_sessions (id, owner_id, title, started_at, client_operation_id, plan_day_id)
         values ($1,$2,$3,$4,$5,$6) returning *`,
        [body.id, userId, body.title, body.started_at, idemKey(req), body.plan_day_id ?? null],
      );
      const w = workoutOut(rows[0]);
      return { status: 201, body: wrap(req, w, w.version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.patch('/v1/workouts/:id', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const body = parse(PatchWorkout, req.body);
    const match = parse(IfMatchHeader, req.headers['if-match']);
    const expected = Number(match.slice(1, -1));
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query(
        `update public.workout_sessions set
           title = coalesce($3, title), status = coalesce($4, status), ended_at = coalesce($5, ended_at)
         where id = $1 and version = $2 returning *`,
        [id, expected, body.title ?? null, body.status ?? null, body.ended_at ?? null],
      );
      if (!rows[0]) {
        const cur = await c.query('select * from public.workout_sessions where id = $1', [id]);
        if (!cur.rows[0]) throw new HttpError(404, 'not_found', 'Resource not found');
        throw new HttpError(409, 'conflict', 'Stale version', [], { current: workoutOut(cur.rows[0]) });
      }
      const w = workoutOut(rows[0]);
      return { status: 200, body: wrap(req, w, w.version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.post('/v1/workouts/:id/sets', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const b = parse(ConfirmSet, req.body);
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query('select * from public.confirm_set($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)', [idemKey(req), b.id, id, b.exercise_id, b.set_index, b.reps, b.weight, b.unit, b.rpe ?? null, b.source, b.performed_at]);
      const s = setOut(rows[0]);
      return { status: 201, body: wrap(req, s, s.version) };
    });
    return reply.status(out.status).send(out.body);
  });

  const ctx = { app, pool, authenticate, recentAuthAgeSeconds, mutate, wrap, idemKey, parse };
  registerExtraRoutes(ctx);
  registerPlanRoutes(ctx);
  registerHealthRoutes(ctx);
  registerInsightRoutes(ctx);
  registerSocialRoutes(ctx);
  registerTrainingRoutes(ctx);
  registerNotifyRoutes(ctx);
  registerBodyRoutes(ctx);
  registerCalendarRoutes(ctx);
  registerAdminRoutes(ctx);
  registerGenerateRoutes(ctx);
  registerMemoryRoutes(ctx);
  registerReportsRoutes(ctx);
  registerMealRoutes(ctx, providers ?? {});
  registerVoiceRoutes(ctx, providers?.voice);
  registerJournalRoutes(ctx);
  registerProgramRoutes(ctx);
  registerEquipmentRoutes(ctx, providers?.equipment);
  registerVideoRoutes(ctx);
  registerAssessmentRoutes(ctx);
  registerWearableRoutes(ctx, providers?.wearable ?? new SandboxWearable());
  registerCoachRoutes(ctx);
  registerSyncRoutes(ctx);
  extend?.(ctx);

  return app;
}
