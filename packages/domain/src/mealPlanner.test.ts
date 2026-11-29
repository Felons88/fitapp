import { describe, it, expect } from 'vitest';
import { planDay, type MealCandidate } from './mealPlanner.js';

const CATS: MealCandidate[] = [
  { id: 'b1', name: 'Oats+berries', mealSlot: 'breakfast', calories: 450, proteinG: 18, carbsG: 60, fatG: 12, priceCents: 300, tags: ['vegetarian'] },
  { id: 'b2', name: 'Eggs+toast', mealSlot: 'breakfast', calories: 520, proteinG: 30, carbsG: 40, fatG: 22, priceCents: 350, allergens: ['egg', 'gluten'] },
  { id: 'l1', name: 'Chicken bowl', mealSlot: 'lunch', calories: 600, proteinG: 45, carbsG: 55, fatG: 18, priceCents: 700 },
  { id: 'l2', name: 'Peanut noodles', mealSlot: 'lunch', calories: 650, proteinG: 22, carbsG: 80, fatG: 25, priceCents: 500, allergens: ['peanut'] },
  { id: 'd1', name: 'Salmon+rice', mealSlot: 'dinner', calories: 620, proteinG: 40, carbsG: 60, fatG: 24, priceCents: 900, tags: ['fish'] },
  { id: 's1', name: 'Yogurt', mealSlot: 'snack', calories: 180, proteinG: 15, carbsG: 18, fatG: 5, priceCents: 150, allergens: ['milk'] },
  { id: 's2', name: 'Apple+nuts', mealSlot: 'snack', calories: 220, proteinG: 6, carbsG: 25, fatG: 12, priceCents: 200, allergens: ['nuts'] },
];
const T = { calories: 2200, proteinG: 140, carbsG: 220, fatG: 75 };

describe('planDay (F34)', () => {
  it('composes a full day within tolerance', () => {
    const p = planDay({ candidates: CATS, targets: T });
    expect(p.meals.map((m) => m.meal.mealSlot)).toEqual(['breakfast', 'lunch', 'dinner', 'snack']);
    expect(p.withinTargets).toBe(true);
    expect(p.budgetCents).toBeUndefined();
  });
  it('excludes allergens — never picks a containing meal', () => {
    const p = planDay({ candidates: CATS, targets: T, prefs: { allergens: ['peanut', 'nuts'] } });
    const ids = p.meals.map((m) => m.meal.id);
    expect(ids).not.toContain('l2');
    expect(ids).not.toContain('s2');
  });
  it('excludes disliked tags', () => {
    const p = planDay({ candidates: CATS, targets: T, prefs: { dislikedTags: ['fish'] } });
    expect(p.meals.map((m) => m.meal.id)).not.toContain('d1');
    expect(p.warnings.some((w) => w.includes('no eligible dinner'))).toBe(true);
  });
  it('respects daily budget: picks affordable meals', () => {
    const p = planDay({ candidates: CATS, targets: T, prefs: { dailyBudgetCents: 1200 } });
    expect(p.budgetCents).toBeLessThanOrEqual(1200);
  });
  it('warns when protein undershoots target', () => {
    const p = planDay({ candidates: CATS, targets: { ...T, proteinG: 300 } });
    expect(p.warnings.some((w) => w.includes('protein'))).toBe(true);
  });
  it('warns when no slot option survives filtering', () => {
    const p = planDay({ candidates: CATS, targets: T, prefs: { allergens: ['egg', 'gluten', 'milk', 'nuts', 'peanut'], dislikedTags: ['fish', 'vegetarian'] } });
    expect(p.warnings.length).toBeGreaterThan(0);
  });
});
