import { randomUUID } from 'node:crypto';
import { z } from 'zod';
import type { FastifyReply, FastifyRequest } from 'fastify';
import { IfMatchHeader, ProgramEnroll } from '@repsense/contracts';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

const Params = z.object({ id: z.string().uuid() });
type Row = Record<string, any>;

const templateOut = (r: Row) => ({
  id: r.id,
  slug: r.slug,
  title: r.title,
  career_area: r.career_area,
  description: r.description,
  // null = general conditioning, not an official test standard (F19 honest labeling)
  source_label: r.source_label ?? null,
  source_version: r.source_version ?? null,
  weeks: r.weeks,
  level: r.level,
  version: r.version,
});
const dayOut = (r: Row) => ({ id: r.id, week: r.week, day_index: r.day_index, title: r.title, exercises: r.exercises });
const enrollmentOut = (r: Row) => ({
  id: r.id,
  owner_id: r.owner_id,
  template_id: r.template_id,
  plan_id: r.plan_id ?? null,
  status: r.status,
  started_on: r.started_on instanceof Date ? r.started_on.toISOString().slice(0, 10) : String(r.started_on).slice(0, 10),
  version: r.version,
});

export function registerProgramRoutes({ app, pool, authenticate, mutate, wrap, idemKey, parse }: Ctx) {
  // ---------- F19 specialized career training ----------

  // Published catalog. RLS limits visibility to published templates; source
  // labels ride along so clients can show provenance honestly.
  app.get('/v1/programs', async (req) => {
    const userId = await authenticate(req);
    const rows = await withUser(pool, userId, (c) =>
      c.query('select * from public.program_templates order by career_area, title').then((r) => r.rows as Row[]),
    );
    return wrap(req, rows.map(templateOut), 0);
  });

  app.get('/v1/programs/:id', async (req) => {
    const userId = await authenticate(req);
    const { id } = parse(Params, req.params);
    const out = await withUser(pool, userId, async (c) => {
      const t = (await c.query('select * from public.program_templates where id = $1', [id])).rows[0];
      if (!t) throw new HttpError(404, 'not_found', 'Resource not found'); // unpublished is invisible under RLS
      const days = (await c.query('select * from public.program_days where template_id = $1 order by week, day_index', [id])).rows as Row[];
      return { t, days };
    });
    return wrap(req, { ...templateOut(out.t), days: out.days.map(dayOut) }, out.t.version);
  });

  // Adopt a published program: creates the enrollment plus a real plan +
  // plan_days tree (F12 schema) so the program is visible in GET /v1/plans.
  // Idempotent per Idempotency-Key via mutate; a second distinct enroll while
  // one is active conflicts (unique partial index is the race backstop).
  app.post('/v1/programs/:id/enroll', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const b = parse(ProgramEnroll, req.body);
    const out = await mutate(req, async (c, userId) => {
      const t = (await c.query('select * from public.program_templates where id = $1', [id])).rows[0];
      if (!t) throw new HttpError(404, 'not_found', 'Resource not found');
      const dup = (await c.query(`select * from public.program_enrollments where template_id = $1 and status = 'active'`, [id])).rows[0];
      if (dup) throw new HttpError(409, 'conflict', 'Already enrolled in this program', [], { current: enrollmentOut(dup) });

      const planId = randomUUID();
      await c.query('insert into public.plans (id, owner_id, name, goal, client_operation_id) values ($1,$2,$3,$4,$5)', [
        planId,
        userId,
        t.title.slice(0, 80),
        'general',
        idemKey(req),
      ]);
      const days = (await c.query('select * from public.program_days where template_id = $1 order by week, day_index', [id])).rows as Row[];
      for (const [i, d] of days.entries()) {
        await c.query('insert into public.plan_days (id, owner_id, plan_id, position, name) values ($1,$2,$3,$4,$5)', [
          randomUUID(),
          userId,
          planId,
          i,
          `W${d.week} ${d.title}`.slice(0, 80),
        ]);
      }
      const { rows } = await c.query(
        `insert into public.program_enrollments (id, owner_id, template_id, plan_id, status, started_on, client_operation_id)
         values ($1,$2,$3,$4,'active', current_date, $5) returning *`,
        [b.id, userId, id, planId, idemKey(req)],
      );
      return { status: 201, body: wrap(req, enrollmentOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  // Terminal transitions on an active enrollment, optimistic-locked by If-Match.
  const transition = (to: 'completed' | 'dropped') => async (req: FastifyRequest, reply: FastifyReply) => {
    const { id } = parse(Params, req.params);
    const expected = Number(parse(IfMatchHeader, req.headers['if-match']).slice(1, -1));
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query(
        `update public.program_enrollments set status = $3 where id = $1 and version = $2 and status = 'active' returning *`,
        [id, expected, to],
      );
      if (!rows[0]) {
        const cur = (await c.query('select * from public.program_enrollments where id = $1', [id])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        if (cur.version !== expected) throw new HttpError(409, 'conflict', 'Stale version', [], { current: enrollmentOut(cur) });
        throw new HttpError(409, 'conflict', 'Enrollment is not active', [], { current: enrollmentOut(cur) });
      }
      return { status: 200, body: wrap(req, enrollmentOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  };
  app.post('/v1/programs/enrollments/:id/complete', transition('completed'));
  app.post('/v1/programs/enrollments/:id/drop', transition('dropped'));
}
