import { CheckIn, FoodEntry, NutritionInputSchema, WaterEntry } from '@repsense/contracts';
import { nutritionTargets, readiness } from '@repsense/domain';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const iso = (d: Date | string) => new Date(d).toISOString();

export function registerHealthRoutes({ app, pool, authenticate, mutate, wrap, idemKey, parse }: Ctx) {
  app.post('/v1/nutrition/targets', async (req, reply) => {
    const input = parse(NutritionInputSchema, req.body);
    const r = nutritionTargets(input);
    const out = await mutate(req, async (c, userId) => {
      if (r.status === 'invalid_input') throw new HttpError(422, 'validation_failed', `Invalid ${r.field}`, [{ field: r.field, message: 'out of range' }]);
      if (r.status === 'refer_professional') {
        await c.query('select public.save_nutrition_targets($1,$2,$3,$4,$5,$6,$7,$8,$9)', ['refer_professional', null, null, null, null, null, null, null, JSON.stringify(input)]);
        return { status: 200, body: wrap(req, r, 0) };
      }
      await c.query('select public.save_nutrition_targets($1,$2,$3,$4,$5,$6,$7,$8,$9)', ['estimate', r.kcal, r.proteinG, r.fatG, r.carbsG, r.bmr, r.tdee, r.method, JSON.stringify(input)]);
      return { status: 200, body: wrap(req, r, 0) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/nutrition/targets', async (req) => {
    const userId = await authenticate(req);
    const r = (await withUser(pool, userId, (c) => c.query('select * from public.nutrition_targets'))).rows[0];
    if (!r) throw new HttpError(404, 'not_found', 'No targets computed yet');
    return wrap(req, { status: r.status, kcal: r.kcal, protein_g: r.protein_g, fat_g: r.fat_g, carbs_g: r.carbs_g, bmr: r.bmr, tdee: r.tdee, method: r.method }, r.version);
  });

  app.post('/v1/nutrition/entries', async (req, reply) => {
    const b = parse(FoodEntry, req.body);
    if (!DATE_RE.test(b.local_date)) throw new HttpError(422, 'validation_failed', 'Invalid date');
    const out = await mutate(req, async (c, userId) => {
      const { rows } = await c.query(
        'insert into public.food_entries (id, owner_id, local_date, description, kcal, protein_g, is_estimate, source, client_operation_id) values ($1,$2,$3,$4,$5,$6,$7,$8,$9) returning *',
        [b.id, userId, b.local_date, b.description, b.kcal ?? null, b.protein_g ?? null, b.is_estimate, 'manual', idemKey(req)],
      );
      return { status: 201, body: wrap(req, rows[0], 1) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/nutrition/day', async (req) => {
    const userId = await authenticate(req);
    const date = String((req.query as { date?: string }).date ?? '');
    if (!DATE_RE.test(date)) throw new HttpError(422, 'validation_failed', 'date=YYYY-MM-DD required');
    const d = await withUser(pool, userId, async (c) => ({
      entries: (await c.query('select * from public.food_entries where local_date = $1 order by created_at', [date])).rows,
      totals: (await c.query('select coalesce(sum(kcal),0)::int kcal, coalesce(sum(protein_g),0)::float protein_g from public.food_entries where local_date = $1', [date])).rows[0],
      target: (await c.query('select kcal, protein_g from public.nutrition_targets where status = $1', ['estimate'])).rows[0] ?? null,
    }));
    return wrap(req, { ...d, estimate: d.entries.every((e) => e.is_estimate) }, 0);
  });

  app.post('/v1/hydration/entries', async (req, reply) => {
    const b = parse(WaterEntry, req.body);
    const out = await mutate(req, async (c, userId) => {
      const { rows } = await c.query('insert into public.water_entries (id, owner_id, local_date, ml, client_operation_id) values ($1,$2,$3,$4,$5) returning id', [b.id, userId, b.local_date, b.ml, idemKey(req)]);
      return { status: 201, body: wrap(req, { id: rows[0].id }, 1) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/hydration/day', async (req) => {
    const userId = await authenticate(req);
    const date = String((req.query as { date?: string }).date ?? '');
    if (!DATE_RE.test(date)) throw new HttpError(422, 'validation_failed', 'date=YYYY-MM-DD required');
    const d = await withUser(pool, userId, async (c) => ({
      total_ml: Number((await c.query('select coalesce(sum(ml),0)::int n from public.water_entries where local_date = $1', [date])).rows[0].n),
      entries: (await c.query('select id, ml, created_at from public.water_entries where local_date = $1 order by created_at', [date])).rows,
    }));
    return wrap(req, d, 0);
  });

  app.post('/v1/recovery/checkins', async (req, reply) => {
    const b = parse(CheckIn, req.body);
    const r = readiness({ sleepHours: b.sleep_hours, energy: b.energy, soreness: b.soreness, painReported: b.pain_reported });
    const out = await mutate(req, async (c, userId) => {
      const { rows } = await c.query(
        `insert into public.recovery_checkins (id, owner_id, local_date, sleep_hours, energy, soreness, pain_reported, client_operation_id)
         values ($1,$2,$3,$4,$5,$6,$7,$8)
         on conflict (owner_id, local_date) do update set sleep_hours = $4, energy = $5, soreness = $6, pain_reported = $7
         returning *`,
        [b.id, userId, b.local_date, b.sleep_hours ?? null, b.energy ?? null, b.soreness ?? null, b.pain_reported, idemKey(req)],
      );
      return { status: 201, body: wrap(req, { checkin_id: rows[0].id, readiness: { status: r.status, score: r.status === 'scored' ? r.score : undefined, label: r.status === 'scored' ? r.label : undefined, confidence: r.confidence, missing: r.missing, stop_guidance: r.status === 'scored' ? r.stopGuidance : false, explanation: r.explanation, recorded_at: iso(rows[0].updated_at) } }, 1) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/recovery/checkins/:date', async (req) => {
    const userId = await authenticate(req);
    const date = (req.params as { date: string }).date;
    if (!DATE_RE.test(date)) throw new HttpError(422, 'validation_failed', 'Invalid date');
    const r = (await withUser(pool, userId, (c) => c.query('select * from public.recovery_checkins where local_date = $1', [date]))).rows[0];
    if (!r) throw new HttpError(404, 'not_found', 'No check-in for that date');
    return wrap(req, r, r.version);
  });
}
