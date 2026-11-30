import type { FastifyReply, FastifyRequest } from 'fastify';
import { planDay, type DayTargets, type MealCandidate } from '@repsense/domain';
import { OpenFoodFactsLookup, SandboxFoodPhoto, type FoodLookupProvider, type FoodPhotoProvider } from '@repsense/providers';
import { withUser } from './db.js';
import { HttpError } from './errors.js';
import type { Ctx } from './routes-extra.js';

const SLOTS = new Set(['breakfast', 'lunch', 'dinner', 'snack']);

function validCandidate(x: unknown): x is MealCandidate {
  if (typeof x !== 'object' || x === null) return false;
  const c = x as Record<string, unknown>;
  return typeof c.id === 'string' && typeof c.name === 'string' &&
    typeof c.mealSlot === 'string' && SLOTS.has(c.mealSlot) &&
    typeof c.calories === 'number' && c.calories >= 0 &&
    typeof c.proteinG === 'number' && typeof c.carbsG === 'number' && typeof c.fatG === 'number';
}

export function registerMealRoutes(ctx: Ctx, deps: { foodLookup?: FoodLookupProvider; foodPhoto?: FoodPhotoProvider } = {}): void {
  const { app, pool, authenticate, wrap } = ctx;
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
}
