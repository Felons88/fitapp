import { z } from 'zod';
import type { FastifyRequest } from 'fastify';
import { CalendarQuery, IfMatchHeader, PatchScheduledSession, ScheduleSession } from '@repsense/contracts';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

const Params = z.object({ id: z.string().uuid() });
type Row = Record<string, any>;
const iso = (d: Date | string | null) => (d === null ? null : new Date(d).toISOString());
const dstr = (d: Date | string): string => (typeof d === 'string' ? d.slice(0, 10) : new Date(d).toISOString().slice(0, 10));

const entryOut = (r: Row) => ({
  id: r.id,
  owner_id: r.owner_id,
  plan_id: r.plan_id ?? null,
  workout_session_id: r.workout_session_id ?? null,
  local_date: dstr(r.local_date),
  title: r.title,
  status: r.status,
  reminder_minutes_before: r.reminder_minutes_before ?? null,
  version: r.version,
});
const workoutOut = (r: Row) => ({
  id: r.id, owner_id: r.owner_id, title: r.title, status: r.status,
  started_at: iso(r.started_at), ended_at: iso(r.ended_at), version: r.version,
});

// F18 workout calendar. Planned entries are metadata only: streaks read
// workout_sessions, so nothing here counts until linked to a real workout.
export function registerCalendarRoutes({ app, pool, authenticate, mutate, wrap, idemKey, parse }: Ctx) {
  const expected = (req: FastifyRequest) => Number(parse(IfMatchHeader, req.headers['if-match']).slice(1, -1));

  // Idempotent: shared claim-key replay + unique (owner_id, client_operation_id).
  app.post('/v1/calendar/schedule', async (req, reply) => {
    const b = parse(ScheduleSession, req.body);
    const out = await mutate(req, async (c, userId) => {
      if (b.plan_id) {
        const ok = (await c.query('select 1 from public.plans where id = $1', [b.plan_id])).rows[0];
        if (!ok) throw new HttpError(422, 'validation_failed', 'Invalid request', [{ field: 'plan_id', message: 'plan not found' }]);
      }
      const { rows } = await c.query(
        `insert into public.scheduled_sessions (id, owner_id, plan_id, local_date, title, reminder_minutes_before, client_operation_id)
         values ($1,$2,$3,$4,$5,$6,$7) returning *`,
        [b.id, userId, b.plan_id ?? null, b.local_date, b.title, b.reminder_minutes_before ?? null, idemKey(req)],
      );
      return { status: 201, body: wrap(req, entryOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  // Month window only; the week view is derived client-side from this payload.
  app.get('/v1/calendar', async (req) => {
    const userId = await authenticate(req);
    const q = parse(CalendarQuery, req.query);
    const start = `${q.month}-01`;
    const out = await withUser(pool, userId, async (c) => ({
      scheduled: (await c.query(
        `select * from public.scheduled_sessions
          where local_date >= $1::date and local_date < ($1::date + interval '1 month')::date
          order by local_date, created_at`,
        [start],
      )).rows as Row[],
      workouts: (await c.query(
        `select * from public.workout_sessions
          where started_at >= $1::date and started_at < ($1::date + interval '1 month')
          order by started_at`,
        [start],
      )).rows as Row[],
    }));
    return wrap(req, { month: q.month, scheduled: out.scheduled.map(entryOut), workouts: out.workouts.map(workoutOut) }, 0);
  });

  // Transitions out of 'planned' only: ->completed requires a real workout the
  // caller can see (RLS), ->rescheduled requires a new local_date, ->skipped is
  // final. Completed (and otherwise non-planned) entries are immutable.
  app.patch('/v1/calendar/:id', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const b = parse(PatchScheduledSession, req.body);
    const match = expected(req);
    const out = await mutate(req, async (c) => {
      if (b.status === 'completed' && !b.workout_session_id) {
        throw new HttpError(422, 'validation_failed', 'Invalid request', [
          { field: 'workout_session_id', message: 'required to mark a scheduled session completed' },
        ]);
      }
      if (b.status === 'rescheduled' && !b.local_date) {
        throw new HttpError(422, 'validation_failed', 'Invalid request', [{ field: 'local_date', message: 'required to reschedule' }]);
      }
      if (b.workout_session_id) {
        const ok = (await c.query('select 1 from public.workout_sessions where id = $1', [b.workout_session_id])).rows[0];
        if (!ok) throw new HttpError(422, 'validation_failed', 'Invalid request', [{ field: 'workout_session_id', message: 'workout not found' }]);
      }
      const { rows } = await c.query(
        `update public.scheduled_sessions set
           title = coalesce($3, title),
           local_date = coalesce($4, local_date),
           reminder_minutes_before = case when $5::boolean then $6 else reminder_minutes_before end,
           status = coalesce($7, status),
           workout_session_id = coalesce($8, workout_session_id)
         where id = $1 and version = $2 and status = 'planned'
         returning *`,
        [id, match, b.title ?? null, b.local_date ?? null, b.reminder_minutes_before !== undefined, b.reminder_minutes_before ?? null, b.status ?? null, b.workout_session_id ?? null],
      );
      if (!rows[0]) {
        const cur = (await c.query('select * from public.scheduled_sessions where id = $1', [id])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        if (cur.version !== match) throw new HttpError(409, 'conflict', 'Stale version', [], { current: entryOut(cur) });
        throw new HttpError(409, 'conflict', `Scheduled entry is '${cur.status}' and cannot be modified`, [], { current: entryOut(cur) });
      }
      return { status: 200, body: wrap(req, entryOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  // Planned entries only, optimistic-locked by If-Match.
  app.delete('/v1/calendar/:id', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const match = expected(req);
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query(`delete from public.scheduled_sessions where id = $1 and version = $2 and status = 'planned' returning id`, [id, match]);
      if (!rows[0]) {
        const cur = (await c.query('select * from public.scheduled_sessions where id = $1', [id])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        if (cur.version !== match) throw new HttpError(409, 'conflict', 'Stale version', [], { current: entryOut(cur) });
        throw new HttpError(409, 'conflict', `Scheduled entry is '${cur.status}' and cannot be deleted`, [], { current: entryOut(cur) });
      }
      return { status: 200, body: wrap(req, { id, deleted: true }, 0) };
    });
    return reply.status(out.status).send(out.body);
  });
}
