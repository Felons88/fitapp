import { randomUUID } from 'node:crypto';
import type { PoolClient } from 'pg';
import { CopyRoutine, CreateRoutine, IfMatchHeader, PatchRoutine, SubstituteEntry, SubstitutesQuery } from '@repsense/contracts';
import { withUser } from './db.js';
import { HttpError } from './errors.js';
import type { Ctx } from './routes-extra.js';

type Row = Record<string, any>;
const iso = (d: Date | string) => new Date(d).toISOString();

const guardId = (id: string) => {
  if (!/^[0-9a-f-]{36}$/i.test(id)) throw new HttpError(422, 'validation_failed', 'Invalid id');
  return id;
};

async function loadRoutine(c: PoolClient, id: string) {
  const r = (await c.query('select * from public.routines where id = $1', [id])).rows[0];
  if (!r) return null;
  const ex = (await c.query('select * from public.routine_exercises where routine_id = $1 order by position', [id])).rows as Row[];
  return {
    id: r.id, name: r.name, archived: r.archived, version: r.version,
    exercises: ex.map((e) => ({ id: e.id, exercise_id: e.exercise_id, position: e.position, target_sets: e.target_sets, rep_min: e.rep_min, rep_max: e.rep_max, rest_seconds: e.rest_seconds })),
  };
}

// Every referenced exercise must exist and be published. The catalog RLS
// policy already hides drafts from `authenticated`, so a count mismatch means
// the client sent an unknown or unpublished id.
async function assertPublished(c: PoolClient, ids: string[]) {
  if (!ids.length) return;
  const { rows } = await c.query("select id from public.exercises where id = any($1::uuid[]) and status = 'published'", [ids]);
  if (rows.length !== new Set(ids).size) {
    throw new HttpError(422, 'validation_failed', 'Invalid request', [{ field: 'exercises', message: 'all exercise_ids must reference published exercises' }]);
  }
}

const expectedVersion = (req: { headers: Record<string, unknown> }, parse: Ctx['parse']) =>
  Number(parse(IfMatchHeader, req.headers['if-match']).slice(1, -1));

export function registerTrainingRoutes({ app, pool, authenticate, mutate, wrap, idemKey, parse }: Ctx) {
  // ---------- F14 custom routine management ----------

  app.post('/v1/routines', async (req, reply) => {
    const b = parse(CreateRoutine, req.body);
    const out = await mutate(req, async (c, userId) => {
      await assertPublished(c, b.exercises.map((e) => e.exercise_id));
      await c.query('insert into public.routines (id, owner_id, name, client_operation_id) values ($1,$2,$3,$4)', [b.id, userId, b.name, idemKey(req)]);
      for (const [i, e] of b.exercises.entries()) {
        await c.query(
          'insert into public.routine_exercises (id, owner_id, routine_id, exercise_id, position, target_sets, rep_min, rep_max, rest_seconds) values ($1,$2,$3,$4,$5,$6,$7,$8,$9)',
          [e.id, userId, b.id, e.exercise_id, i, e.target_sets, e.rep_min, e.rep_max, e.rest_seconds],
        );
      }
      const routine = await loadRoutine(c, b.id);
      return { status: 201, body: wrap(req, routine, routine!.version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/routines', async (req) => {
    const userId = await authenticate(req);
    const routines = await withUser(pool, userId, async (c) => {
      const ids = (await c.query('select id from public.routines where not archived order by created_at desc limit 100')).rows as Row[];
      return Promise.all(ids.map((r) => loadRoutine(c, r.id)));
    });
    return wrap(req, routines, 0);
  });

  app.get('/v1/routines/:id', async (req) => {
    const userId = await authenticate(req);
    const id = guardId((req.params as { id: string }).id);
    const routine = await withUser(pool, userId, (c) => loadRoutine(c, id));
    if (!routine) throw new HttpError(404, 'not_found', 'Resource not found');
    return wrap(req, routine, routine.version);
  });

  // safe_patch pattern: nullable params via coalesce keep omitted fields; the
  // version guard returns 404/409 like the plans route.
  app.patch('/v1/routines/:id', async (req, reply) => {
    const id = guardId((req.params as { id: string }).id);
    const b = parse(PatchRoutine, req.body);
    const expected = expectedVersion(req, parse);
    const out = await mutate(req, async (c, userId) => {
      const r = await c.query('update public.routines set name = coalesce($3,name), archived = coalesce($4,archived) where id = $1 and version = $2 returning id', [id, expected, b.name ?? null, b.archived ?? null]);
      if (!r.rowCount) {
        const cur = await loadRoutine(c, id);
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        throw new HttpError(409, 'conflict', 'Stale version', [], { current: cur });
      }
      if (b.exercises) {
        // ordered-list replacement: position is the array index
        await assertPublished(c, b.exercises.map((e) => e.exercise_id));
        await c.query('delete from public.routine_exercises where routine_id = $1', [id]);
        for (const [i, e] of b.exercises.entries()) {
          await c.query(
            'insert into public.routine_exercises (id, owner_id, routine_id, exercise_id, position, target_sets, rep_min, rep_max, rest_seconds) values (coalesce($1::uuid, gen_random_uuid()),$2,$3,$4,$5,$6,$7,$8,$9)',
            [e.id ?? null, userId, id, e.exercise_id, i, e.target_sets, e.rep_min, e.rep_max, e.rest_seconds],
          );
        }
      }
      const routine = await loadRoutine(c, id);
      return { status: 200, body: wrap(req, routine, routine!.version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.delete('/v1/routines/:id', async (req, reply) => {
    const id = guardId((req.params as { id: string }).id);
    const expected = expectedVersion(req, parse);
    const out = await mutate(req, async (c) => {
      const r = await c.query('delete from public.routines where id = $1 and version = $2 returning id', [id, expected]);
      if (!r.rowCount) {
        const cur = (await c.query('select id, version from public.routines where id = $1', [id])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        throw new HttpError(409, 'conflict', 'Stale version', [], { current: cur });
      }
      return { status: 200, body: wrap(req, { id, deleted: true }, 0) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.post('/v1/routines/:id/copy', async (req, reply) => {
    const id = guardId((req.params as { id: string }).id);
    const b = parse(CopyRoutine, req.body);
    const out = await mutate(req, async (c, userId) => {
      const src = await loadRoutine(c, id);
      if (!src) throw new HttpError(404, 'not_found', 'Resource not found');
      const name = (b.name ?? `${src.name} (copy)`).slice(0, 80);
      await c.query('insert into public.routines (id, owner_id, name, client_operation_id) values ($1,$2,$3,$4)', [b.id, userId, name, idemKey(req)]);
      await c.query(
        `insert into public.routine_exercises (id, owner_id, routine_id, exercise_id, position, target_sets, rep_min, rep_max, rest_seconds)
         select gen_random_uuid(), owner_id, $2, exercise_id, position, target_sets, rep_min, rep_max, rest_seconds
           from public.routine_exercises where routine_id = $1 order by position`,
        [id, b.id],
      );
      const routine = await loadRoutine(c, b.id);
      return { status: 201, body: wrap(req, routine, routine!.version) };
    });
    return reply.status(out.status).send(out.body);
  });

  // ---------- F16 smart exercise substitutions ----------

  // Published substitution rules for one exercise, optionally filtered by reason.
  app.get('/v1/exercises/:id/substitutes', async (req) => {
    const userId = await authenticate(req);
    const id = guardId((req.params as { id: string }).id);
    const q = parse(SubstitutesQuery, req.query);
    const rows = await withUser(pool, userId, async (c) => {
      const ex = (await c.query('select id from public.exercises where id = $1', [id])).rows[0];
      if (!ex) throw new HttpError(404, 'not_found', 'Resource not found');
      const r = await c.query(
        `select s.id, s.to_exercise_id, s.reason_code, s.note, s.provisional, e.name
           from public.exercise_substitutions s join public.exercises e on e.id = s.to_exercise_id
          where s.from_exercise_id = $1 and ($2::text is null or s.reason_code = $2)
          order by s.reason_code, e.name`,
        [id, q.reason ?? null],
      );
      return r.rows as Row[];
    });
    return wrap(req, rows.map((r) => ({ id: r.id, exercise_id: r.to_exercise_id, name: r.name, reason_code: r.reason_code, note: r.note === '' ? null : r.note, provisional: r.provisional })), 0);
  });

  // Swap one plan entry for an allowed substitute. If-Match guards the plan
  // aggregate version; the swap is recorded in plan_exercise_substitutions.
  app.post('/v1/plans/:plan_id/exercises/:entry_id/substitute', async (req, reply) => {
    const p = req.params as { plan_id: string; entry_id: string };
    const planId = guardId(p.plan_id);
    const entryId = guardId(p.entry_id);
    const b = parse(SubstituteEntry, req.body);
    const expected = expectedVersion(req, parse);
    const out = await mutate(req, async (c, userId) => {
      const bump = await c.query('update public.plans set name = name where id = $1 and version = $2 returning version', [planId, expected]);
      if (!bump.rowCount) {
        const cur = (await c.query('select version from public.plans where id = $1', [planId])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        throw new HttpError(409, 'conflict', 'Stale version', [], { current: { id: planId, version: cur.version } });
      }
      const entry = (await c.query(
        `select e.* from public.plan_exercises e join public.plan_days d on d.id = e.plan_day_id
          where e.id = $1 and d.plan_id = $2`,
        [entryId, planId],
      )).rows[0];
      if (!entry) throw new HttpError(404, 'not_found', 'Resource not found');
      const rule = (await c.query(
        `select id, reason_code from public.exercise_substitutions
          where from_exercise_id = $1 and to_exercise_id = $2 and ($3::text is null or reason_code = $3)
          order by reason_code limit 1`,
        [entry.exercise_id, b.to_exercise_id, b.reason_code ?? null],
      )).rows[0];
      if (!rule) {
        throw new HttpError(422, 'validation_failed', 'Invalid request', [{ field: 'to_exercise_id', message: 'no published substitution rule for this exercise pair' }]);
      }
      const upd = (await c.query('update public.plan_exercises set exercise_id = $2 where id = $1 returning *', [entryId, b.to_exercise_id])).rows[0];
      const audit = (await c.query(
        `insert into public.plan_exercise_substitutions (id, owner_id, plan_exercise_id, from_exercise_id, to_exercise_id, reason_code, client_operation_id)
         values ($1,$2,$3,$4,$5,$6,$7) returning *`,
        [randomUUID(), userId, entryId, entry.exercise_id, b.to_exercise_id, rule.reason_code, idemKey(req)],
      )).rows[0];
      return {
        status: 200,
        body: wrap(req, {
          entry: { id: upd.id, plan_day_id: upd.plan_day_id, exercise_id: upd.exercise_id, position: upd.position, target_sets: upd.target_sets, rep_min: upd.rep_min, rep_max: upd.rep_max, rest_seconds: upd.rest_seconds, version: upd.version },
          substitution: { id: audit.id, plan_exercise_id: audit.plan_exercise_id, from_exercise_id: audit.from_exercise_id, to_exercise_id: audit.to_exercise_id, reason_code: audit.reason_code, created_at: iso(audit.created_at) },
        }, bump.rows[0].version),
      };
    });
    return reply.status(out.status).send(out.body);
  });
}
