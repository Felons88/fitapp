export interface MealCandidate {
  id: string;
  name: string;
  mealSlot: 'breakfast' | 'lunch' | 'dinner' | 'snack';
  calories: number;
  proteinG: number;
  carbsG: number;
  fatG: number;
  priceCents?: number;
  allergens?: string[];
  tags?: string[];
}

export interface MealPlanPrefs {
  allergens?: string[];
  dislikedTags?: string[];
  requiredTags?: string[];
  dailyBudgetCents?: number;
}

export interface DayTargets {
  calories: number;
  proteinG: number;
  carbsG: number;
  fatG: number;
}

export interface PlannedMeal {
  meal: MealCandidate;
  warnings: string[];
}

export interface DayPlan {
  meals: PlannedMeal[];
  totals: DayTargets;
  budgetCents?: number;
  withinTargets: boolean;
  warnings: string[];
}

const SLOTS: ReadonlyArray<MealCandidate['mealSlot']> = ['breakfast', 'lunch', 'dinner', 'snack'];
const SLOT_SHARE: Record<MealCandidate['mealSlot'], number> = {
  breakfast: 0.25, lunch: 0.30, dinner: 0.30, snack: 0.15,
};

function eligible(m: MealCandidate, prefs: MealPlanPrefs): string[] {
  const reasons: string[] = [];
  const prefsAll = (prefs.allergens ?? []).map((a) => a.toLowerCase());
  const have = (m.allergens ?? []).map((a) => a.toLowerCase());
  const hits = prefsAll.filter((a) => have.includes(a));
  if (hits.length) reasons.push(`contains excluded allergen(s): ${hits.join(', ')}`);
  const disliked = (prefs.dislikedTags ?? []).map((t) => t.toLowerCase());
  const tags = (m.tags ?? []).map((t) => t.toLowerCase());
  const dHits = disliked.filter((t) => tags.includes(t));
  if (dHits.length) reasons.push(`matches disliked preference: ${dHits.join(', ')}`);
  const required = (prefs.requiredTags ?? []).map((t) => t.toLowerCase());
  const missing = required.filter((t) => !tags.includes(t));
  if (missing.length) reasons.push(`missing required tag(s): ${missing.join(', ')}`);
  return reasons;
}

export function planDay(input: {
  candidates: MealCandidate[];
  targets: DayTargets;
  prefs?: MealPlanPrefs;
  tolerance?: number;
}): DayPlan {
  const prefs = input.prefs ?? {};
  const tol = input.tolerance ?? 0.15;
  const warnings: string[] = [];
  const chosen: PlannedMeal[] = [];

  let budget = prefs.dailyBudgetCents;
  for (const slot of SLOTS) {
    const targetKcal = input.targets.calories * SLOT_SHARE[slot];
    const pool = input.candidates
      .filter((c) => c.mealSlot === slot)
      .map((c) => ({ c, reasons: eligible(c, prefs) }))
      .filter((x) => x.reasons.length === 0)
      .filter((x) => budget == null || x.c.priceCents == null || x.c.priceCents <= budget);
    if (!pool.length) { warnings.push(`no eligible ${slot} option`); continue; }
    pool.sort((a, b) => {
      const da = Math.abs(a.c.calories - targetKcal) + Math.abs(a.c.proteinG - input.targets.proteinG * SLOT_SHARE[slot]);
      const db = Math.abs(b.c.calories - targetKcal) + Math.abs(b.c.proteinG - input.targets.proteinG * SLOT_SHARE[slot]);
      return da - db;
    });
    const pick = pool[0]!.c;
    if (pick.priceCents != null && budget != null) budget -= pick.priceCents;
    chosen.push({ meal: pick, warnings: [] });
  }

  const totals = chosen.reduce<DayTargets>((t, p) => ({
    calories: t.calories + p.meal.calories,
    proteinG: t.proteinG + p.meal.proteinG,
    carbsG: t.carbsG + p.meal.carbsG,
    fatG: t.fatG + p.meal.fatG,
  }), { calories: 0, proteinG: 0, carbsG: 0, fatG: 0 });

  const spent = chosen.reduce((s, p) => s + (p.meal.priceCents ?? 0), 0);
  const within = chosen.length === SLOTS.length &&
    Math.abs(totals.calories - input.targets.calories) <= input.targets.calories * tol;
  if (!within) warnings.push(`day totals ${Math.round(totals.calories)} kcal vs target ${Math.round(input.targets.calories)} kcal (±${Math.round(tol * 100)}%)`);
  if (totals.proteinG < input.targets.proteinG * (1 - tol)) warnings.push('protein below target');

  return {
    meals: chosen,
    totals,
    budgetCents: prefs.dailyBudgetCents != null ? spent : undefined,
    withinTargets: within,
    warnings,
  };
}
