/** F08: rest-period recommendation — deterministic, RPE/goal based. Never auto-coerces. */

export interface RestInput {
  goal: 'strength' | 'hypertrophy' | 'fat_loss' | 'general';
  rpe?: number;              // 1..10 reported effort on last set
  isCompound?: boolean;
  secondsSinceSetEnd?: number;
}

export interface RestAdvice {
  recommendedSec: number;
  rationale: string;
  source: 'deterministic';
}

export function recommendRest(i: RestInput): RestAdvice {
  const base =
    i.goal === 'strength' ? (i.isCompound ? 240 : 150) :
    i.goal === 'hypertrophy' ? 90 :
    i.goal === 'fat_loss' ? 60 : 120;
  let s = base;
  const why: string[] = [`base ${base}s for ${i.goal}${i.isCompound ? ' compound' : ''}`];
  if (i.rpe != null) {
    if (i.rpe >= 9) { s = Math.min(300, s + 90); why.push('RPE ≥9 — extended rest'); }
    else if (i.rpe <= 6 && s > 45) { s = Math.max(45, s - 30); why.push('RPE ≤6 — shortened rest'); }
  }
  return { recommendedSec: s, rationale: why.join('; '), source: 'deterministic' };
}
