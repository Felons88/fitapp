import { randomUUID } from 'node:crypto';
import type { FastifyReply, FastifyRequest } from 'fastify';
import { z } from 'zod';
import { planDay, type DayTargets, type MealCandidate } from '@repsense/domain';
import { OpenFoodFactsLookup, SandboxFoodPhoto, type FoodLookupProvider, type FoodPhotoProvider } from '@repsense/providers';
import { withUser } from './db.js';
import { HttpError } from './errors.js';
import type { Ctx } from './routes-extra.js';

const SLOTS = new Set(['breakfast', 'lunch', 'dinner', 'snack']);
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

const PlanItemIn = z.object({
  id: z.string().uuid().optional(),
  position: z.number().int().min(0).max(500),
  name: z.string().min(1).max(200),
  kcal: z.number().min(0).max(20_000).optional(),
  protein_g: z.number().min(0).max(2_000).optional(),
  carbs_g: z.number().min(0).max(2_000).optional(),
  fat_g: z.number().min(0).max(2_000).optional(),
  source: z.string().min(1).max(40).optional(),
}).strict();
const CreateMealPlan = z.object({
  id: z.string().uuid(),
  local_date: z.string().regex(DATE_RE),
  source: z.enum(['generated', 'manual']).default('generated'),
  targets: z.record(z.string(), z.unknown()).optional(),
  items_source: z.record(z.string(), z.unknown()).optional(),
  items: z.array(PlanItemIn).min(1).max(50),
}).strict();
const PlanParams = z.object({ id: z.string().uuid() });

const iso = (d: Date | string | null) => (d === null ? null : new Date(d).toISOString());
const dateOut = (d: unknown): string => {
  if (d instanceof Date) {
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  }
  return String(d).slice(0, 10);
};
const num = (v: unknown) => (v === null || v === undefined ? null : Number(v));
const itemOut = (r: Record<string, unknown>) => ({
  id: r.id, position: r.position, name: r.name, kcal: num(r.kcal), protein_g: num(r.protein_g),
  carbs_g: num(r.carbs_g), fat_g: num(r.fat_g), source: r.source, created_at: iso(r.created_at as string),
});
const planOut = (r: Record<string, unknown>, items: Record<string, unknown>[]) => ({
  id: r.id, local_date: dateOut(r.local_date), source: r.source, targets: r.targets, items_source: r.items_source,
  items: items.map(itemOut), created_at: iso(r.created_at as string), updated_at: iso(r.updated_at as string), version: r.version,
});

function validCandidate(x: unknown): x is MealCandidate {
  if (typeof x !== 'object' || x === null) return false;
  const c = x as Record<string, unknown>;
  return typeof c.id === 'string' && typeof c.name === 'string' &&
    typeof c.mealSlot === 'string' && SLOTS.has(c.mealSlot) &&
    typeof c.calories === 'number' && c.calories >= 0 &&
    typeof c.proteinG === 'number' && typeof c.carbsG === 'number' && typeof c.fatG === 'number';
}

export function registerMealRoutes(ctx: Ctx, deps: { foodLookup?: FoodLookupProvider; foodPhoto?: FoodPhotoProvider } = {}): void {
  const { app, pool, authenticate, wrap, parse, mutate, idemKey } = ctx;
  const foodLookup = deps.foodLookup ?? new OpenFoodFactsLookup();
  const foodPhoto = deps.foodPhoto ?? new SandboxFoodPhoto();

  /** F32: barcode → product via the live Open Food Facts adapter (keyless, attributed). */
  app.get('/v1/foods/barcode/:code', async (req: FastifyRequest) => {
    await authenticate(req);
    const code = (req.params as { code: string }).code;
    if (!/^[0-9]{4,14}$/.test(code)) throw new HttpError(422, 'validation_failed', 'Barcode must be 4-14 digits');
    const item = await foodLookup.barcode(code);
    if (!item) throw new HttpError(404, 'not_found', 'No product found for this barcode');
    return wrap(req, { item }, 0);
  });

  app.get('/v1/foods/search', async (req: FastifyRequest) => {
    await authenticate(req);
    const q = String((req.query as Record<string, unknown>).q ?? '').trim();
    if (q.length < 2 || q.length > 80) throw new HttpError(422, 'validation_failed', 'q must be 2-80 characters');
    const items = await foodLookup.search(q);
    return wrap(req, { items, provider: foodLookup.status().provider }, 0);
  });

  /** F31: photo analysis — sandbox only; items are always labeled estimates. */
  app.post('/v1/foods/photo-estimate', async (req: FastifyRequest, reply: FastifyReply) => {
    await authenticate(req);
    const b = (req.body ?? {}) as { image_ref?: string };
    if (typeof b.image_ref !== 'string' || !b.image_ref) {
      return reply.code(422).send({ type: 'about:blank', title: 'invalid_input', status: 422, detail: 'image_ref required' });
    }
    const r = await foodPhoto.analyze(b.image_ref);
    return wrap(req, { items: r.items, estimate_only: true, sandbox: r.sandbox, provider: foodPhoto.status().provider }, 0);
  });

  /**
   * F34: deterministic day-plan composition. Candidates are client-supplied (e.g. from
   * the food catalog / barcode lookup); targets default to the user's saved, server-computed
   * nutrition_targets so the client can't inflate them silently.
   */
  app.post('/v1/meals/plan', async (req: FastifyRequest, reply: FastifyReply) => {
    const userId = await authenticate(req);
    const b = (req.body ?? {}) as Record<string, unknown>;
    const candidates = b.candidates;
    if (!Array.isArray(candidates) || !candidates.length || !candidates.every(validCandidate)) {
      return reply.code(422).send({ type: 'about:blank', title: 'invalid_input', status: 422, detail: 'candidates must be a non-empty array of valid meals' });
    }

    let targets: DayTargets | null = null;
    const t = b.targets as Record<string, unknown> | undefined;
    if (t && typeof t.calories === 'number' && typeof t.proteinG === 'number' && typeof t.carbsG === 'number' && typeof t.fatG === 'number') {
      targets = { calories: t.calories, proteinG: t.proteinG, carbsG: t.carbsG, fatG: t.fatG };
    } else {
      const row = await withUser(pool, userId, async (c) =>
        (await c.query('select kcal, protein_g, carbs_g, fat_g from public.nutrition_targets limit 1')).rows[0] as Record<string, number> | undefined);
      if (row) targets = { calories: Number(row.kcal), proteinG: Number(row.protein_g), carbsG: Number(row.carbs_g), fatG: Number(row.fat_g) };
    }
    if (!targets) throw new HttpError(409, 'conflict', 'Set nutrition targets before requesting a meal plan');

    // Optional day-total tolerance (fraction of target kcal, default 15% in planDay).
    const tolerance = b.tolerance;
    if (tolerance !== undefined && (typeof tolerance !== 'number' || !Number.isFinite(tolerance) || tolerance <= 0 || tolerance > 0.5)) {
      return reply.code(422).send({ type: 'about:blank', title: 'invalid_input', status: 422, detail: 'tolerance must be a number in (0, 0.5]' });
    }

    const prefs = (b.prefs ?? {}) as Record<string, unknown>;
    const plan = planDay({
      candidates: candidates as MealCandidate[],
      targets,
      tolerance,
      prefs: {
        allergens: Array.isArray(prefs.allergens) ? prefs.allergens.map(String) : undefined,
        dislikedTags: Array.isArray(prefs.disliked_tags) ? prefs.disliked_tags.map(String) : undefined,
        requiredTags: Array.isArray(prefs.required_tags) ? prefs.required_tags.map(String) : undefined,
        dailyBudgetCents: typeof prefs.daily_budget_cents === 'number' ? prefs.daily_budget_cents : undefined,
      },
    });
    return wrap(req, {
      plan: {
        meals: plan.meals.map((m) => ({ slot: m.meal.mealSlot, meal: m.meal, warnings: m.warnings })),
        totals: plan.totals,
        budget_cents: plan.budgetCents ?? null,
        within_targets: plan.withinTargets,
        warnings: plan.warnings,
      },
      targets_used: targets,
      disclaimer: 'Suggestions are generated from declared ingredient metadata — always verify allergens yourself.',
    }, 0);
  });

  /**
   * F34 persisted plans: POST /v1/meals/plan composes a day plan; this stores the
   * result (or a manual plan) as meal_plans + immutable meal_plan_items in one
   * transaction. Item ids may be client-supplied for offline sync; omitted ids
   * get server uuids.
   */
  app.post('/v1/meals/plans', async (req, reply) => {
    const b = parse(CreateMealPlan, req.body);
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query(
        'insert into public.meal_plans (id, owner_id, local_date, source, targets, items_source, client_operation_id) values ($1, auth.uid(), $2, $3, $4, $5, $6) returning *',
        [b.id, b.local_date, b.source, JSON.stringify(b.targets ?? {}), b.items_source === undefined ? null : JSON.stringify(b.items_source), idemKey(req)]);
      const plan = rows[0] as Record<string, unknown>;
      const items: Record<string, unknown>[] = [];
      for (const it of b.items) {
        const r = await c.query(
          'insert into public.meal_plan_items (id, owner_id, plan_id, position, name, kcal, protein_g, carbs_g, fat_g, source) values ($1, auth.uid(), $2, $3, $4, $5, $6, $7, $8, $9) returning *',
          [it.id ?? randomUUID(), plan.id, it.position, it.name, it.kcal ?? null, it.protein_g ?? null, it.carbs_g ?? null, it.fat_g ?? null, it.source ?? 'catalog']);
        items.push(r.rows[0]);
      }
      return { status: 201, body: wrap(req, planOut(plan, items), plan.version as number) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/meals/plans', async (req) => {
    const userId = await authenticate(req);
    const q = req.query as { from?: string; to?: string };
    const from = q.from ?? null, to = q.to ?? null;
    if ((from !== null && !DATE_RE.test(from)) || (to !== null && !DATE_RE.test(to))) {
      throw new HttpError(422, 'validation_failed', 'from/to must be YYYY-MM-DD');
    }
    const rows = await withUser(pool, userId, (c) =>
      c.query(
        `select p.*, coalesce(json_agg(i.* order by i.position, i.created_at) filter (where i.id is not null), '[]') as items
           from public.meal_plans p left join public.meal_plan_items i on i.plan_id = p.id
          where ($1::date is null or p.local_date >= $1) and ($2::date is null or p.local_date <= $2)
          group by p.id order by p.local_date desc, p.created_at desc limit 200`,
        [from, to]).then((r) => r.rows));
    return wrap(req, { plans: rows.map((r) => planOut(r, r.items as Record<string, unknown>[])) }, 0);
  });

  app.get('/v1/meals/plans/:id', async (req) => {
    const userId = await authenticate(req);
    const { id } = parse(PlanParams, req.params);
    const { plan, items } = await withUser(pool, userId, async (c) => {
      const plan = await c.query('select * from public.meal_plans where id = $1', [id]).then((r) => r.rows[0]);
      if (!plan) throw new HttpError(404, 'not_found', 'Plan not found');
      const items = await c.query('select * from public.meal_plan_items where plan_id = $1 order by position, created_at', [id]).then((r) => r.rows);
      return { plan, items };
    });
    return wrap(req, planOut(plan, items), plan.version);
  });

  /** Items are immutable — deleting a plan cascades to its rows. */
  app.delete('/v1/meals/plans/:id', async (req, reply) => {
    const { id } = parse(PlanParams, req.params);
    const out = await mutate(req, async (c) => {
      const ifMatch = req.headers['if-match'];
      const expected = typeof ifMatch === 'string' ? Number(ifMatch.replaceAll('"', '')) : NaN;
      if (!Number.isInteger(expected)) throw new HttpError(422, 'validation_failed', 'If-Match header required', [{ field: 'if-match', message: 'quoted version integer required' }]);
      const { rows } = await c.query('delete from public.meal_plans where id = $1 and version = $2 returning id', [id, expected]);
      if (!rows.length) {
        const exists = await c.query('select version from public.meal_plans where id = $1', [id]).then((r) => r.rows[0]);
        if (!exists) throw new HttpError(404, 'not_found', 'Plan not found');
        throw new HttpError(409, 'conflict', 'Plan changed', undefined, { current: exists.version });
      }
      return { status: 200, body: wrap(req, { id, deleted: true }, 0) };
    });
    return reply.status(out.status).send(out.body);
  });
}
