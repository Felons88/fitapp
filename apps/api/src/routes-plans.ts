import type { PoolClient } from 'pg';
import { CreatePlan, IfMatchHeader, PatchPlan } from '@repsense/contracts';
import { withUser } from './db.js';
import { HttpError } from './errors.js';
import type { Ctx } from './routes-extra.js';

async function loadPlan(c: PoolClient, id: string) {
  const p = (await c.query('select * from public.plans where id = $1', [id])).rows[0];
  if (!p) return null;
  const days = (await c.query('select * from public.plan_days where plan_id = $1 order by position', [id])).rows;
  const ex = days.length ? (await c.query('select * from public.plan_exercises where plan_day_id = any($1) order by position', [days.map((d) => d.id)])).rows : [];
  return {
    id: p.id, name: p.name, goal: p.goal, archived: p.archived, version: p.version,
    days: days.map((d) => ({
      id: d.id, position: d.position, name: d.name,
      exercises: ex.filter((e) => e.plan_day_id === d.id).map((e) => ({ id: e.id, exercise_id: e.exercise_id, position: e.position, target_sets: e.target_sets, rep_min: e.rep_min, rep_max: e.rep_max, rest_seconds: e.rest_seconds })),
    })),
  };
}

const guardId = (id: string) => {
  if (!/^[0-9a-f-]{36}$/i.test(id)) throw new HttpError(422, 'validation_failed', 'Invalid id');
  return id;
};

export function registerPlanRoutes({ app, pool, authenticate, mutate, wrap, idemKey, parse }: Ctx) {
  app.post('/v1/plans', async (req, reply) => {
    const b = parse(CreatePlan, req.body);
    const out = await mutate(req, async (c, userId) => {
      await c.query('insert into public.plans (id, owner_id, name, goal, client_operation_id) values ($1,$2,$3,$4,$5)', [b.id, userId, b.name, b.goal ?? null, idemKey(req)]);
      for (const [di, d] of b.days.entries()) {
        await c.query('insert into public.plan_days (id, owner_id, plan_id, position, name) values ($1,$2,$3,$4,$5)', [d.id, userId, b.id, di, d.name]);
        for (const [ei, e] of d.exercises.entries()) {
          await c.query(
            'insert into public.plan_exercises (id, owner_id, plan_day_id, exercise_id, position, target_sets, rep_min, rep_max, rest_seconds) values ($1,$2,$3,$4,$5,$6,$7,$8,$9)',
            [e.id, userId, d.id, e.exercise_id, ei, e.target_sets, e.rep_min, e.rep_max, e.rest_seconds],
          );
        }
      }
      const plan = await loadPlan(c, b.id);
      return { status: 201, body: wrap(req, plan, plan!.version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/plans', async (req) => {
    const userId = await authenticate(req);
    const plans = await withUser(pool, userId, async (c) => {
      const ids = (await c.query('select id from public.plans where not archived order by created_at desc limit 100')).rows;
      return Promise.all(ids.map((r) => loadPlan(c, r.id)));
    });
    return wrap(req, plans, 0);
  });

  app.get('/v1/plans/:id', async (req) => {
    const userId = await authenticate(req);
    const id = guardId((req.params as { id: string }).id);
    const plan = await withUser(pool, userId, (c) => loadPlan(c, id));
    if (!plan) throw new HttpError(404, 'not_found', 'Resource not found');
    return wrap(req, plan, plan.version);
  });

  app.patch('/v1/plans/:id', async (req, reply) => {
    const id = guardId((req.params as { id: string }).id);
    const b = parse(PatchPlan, req.body);
    const expected = Number(parse(IfMatchHeader, req.headers['if-match']).slice(1, -1));
    const out = await mutate(req, async (c) => {
      const r = await c.query('update public.plans set name = coalesce($3,name), goal = coalesce($4,goal), archived = coalesce($5,archived) where id = $1 and version = $2 returning id', [id, expected, b.name ?? null, b.goal ?? null, b.archived ?? null]);
      if (!r.rowCount) {
        const cur = await loadPlan(c, id);
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        throw new HttpError(409, 'conflict', 'Stale version', [], { current: cur });
      }
      const plan = await loadPlan(c, id);
      return { status: 200, body: wrap(req, plan, plan!.version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/progress', async (req) => {
    const userId = await authenticate(req);
    const weeks = Math.min(Math.max(Number((req.query as { weeks?: string }).weeks ?? 12) || 12, 1), 104);
    const out = await withUser(pool, userId, async (c) => ({
      weekly: (await c.query('select * from public.weekly_volume($1)', [weeks])).rows,
      records: (await c.query('select * from public.personal_records()')).rows,
    }));
    return wrap(req, {
      weekly_volume: out.weekly.map((r) => ({ week_start: new Date(r.week_start).toISOString().slice(0, 10), sets: Number(r.sets), volume_kg: Number(r.volume_kg) })),
      records: out.records.map((r) => ({
        exercise_id: r.exercise_id, best_weight_kg: Number(r.best_weight_kg),
        best_e1rm_kg: r.best_e1rm_kg === null ? null : Number(r.best_e1rm_kg),
        best_set_volume_kg: Number(r.best_set_volume_kg), achieved_at: new Date(r.achieved_at).toISOString(),
      })),
    }, 0);
  });
}
