import { z } from 'zod';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

// F01: pose-coaching session storage. The camera pipeline runs on-device —
// reps/cues are client-computed estimates stored verbatim for history and
// cross-device sync; the server never re-claims them as truth.
const Event = z.object({
  id: z.string().uuid(),
  kind: z.enum(['rep', 'cue', 'note']),
  payload: z.record(z.string(), z.unknown()).default({}),
  at: z.string().datetime({ offset: true }),
});
const CreateSession = z.object({
  id: z.string().uuid(),
  exercise_id: z.string().uuid().optional(),
  exercise_name: z.string().max(120).default(''),
  started_at: z.string().datetime({ offset: true }),
  ended_at: z.string().datetime({ offset: true }).optional(),
  reps_counted: z.number().int().min(0).max(100000).default(0),
  cues: z.array(z.record(z.string(), z.unknown())).max(500).default([]),
  summary: z.record(z.string(), z.unknown()).default({}),
  events: z.array(Event).max(2000).default([]),
});

const sessionOut = (r: Record<string, any>) => ({
  id: r.id, exercise_id: r.exercise_id, exercise_name: r.exercise_name,
  started_at: new Date(r.started_at).toISOString(),
  ended_at: r.ended_at === null ? null : new Date(r.ended_at).toISOString(),
  reps_counted: r.reps_counted, cues: r.cues, summary: r.summary, version: r.version,
});

export function registerCoachRoutes({ app, pool, authenticate, wrap, parse, mutate, idemKey }: Ctx): void {
  app.get('/v1/coach/sessions', async (req) => {
    const userId = await authenticate(req);
    const limit = Math.min(200, Number((req.query as { limit?: string }).limit ?? 50));
    const rows = await withUser(pool, userId, (c) => c.query(
      `select id, exercise_id, exercise_name, started_at, ended_at, reps_counted, cues, summary, version
         from public.pose_sessions order by started_at desc limit $1`, [limit]).then((r) => r.rows));
    return wrap(req, { sessions: rows.map(sessionOut) }, 0);
  });

  app.post('/v1/coach/sessions', async (req, reply) => {
    const b = parse(CreateSession, req.body);
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query(
        `insert into public.pose_sessions
           (id, owner_id, exercise_id, exercise_name, started_at, ended_at, reps_counted, cues, summary, client_operation_id)
         values ($1, auth.uid(), $2, $3, $4, $5, $6, $7, $8, $9)
         returning id, exercise_id, exercise_name, started_at, ended_at, reps_counted, cues, summary, version`,
        [b.id, b.exercise_id ?? null, b.exercise_name, b.started_at, b.ended_at ?? null,
         b.reps_counted, JSON.stringify(b.cues), JSON.stringify(b.summary), idemKey(req)]);
      for (const e of b.events) {
        await c.query(
          `insert into public.pose_events (id, owner_id, session_id, kind, payload, at)
           values ($1, auth.uid(), $2, $3, $4, $5) on conflict (id) do nothing`,
          [e.id, b.id, e.kind, JSON.stringify(e.payload), e.at]);
      }
      return { status: 201, body: wrap(req, sessionOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });
}
