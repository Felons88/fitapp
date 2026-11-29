export type CheckIn = { sleepHours?: number | null; energy?: number | null; soreness?: number | null; painReported?: boolean };
export type Readiness =
  | { status: 'unknown'; confidence: 0; missing: string[]; explanation: string }
  | { status: 'scored'; score: number; label: 'low' | 'moderate' | 'high'; confidence: number; missing: string[]; components: { name: string; value: number; weight: number }[]; stopGuidance: boolean; explanation: string };

const WEIGHTS = { sleep: 0.4, energy: 0.35, soreness: 0.25 } as const;

/**
 * F38: transparent heuristic, not a medical assessment. Missing signals reduce confidence instead of being guessed.
 * A pain report overrides any score with stop/modify guidance.
 */
export function readiness(c: CheckIn): Readiness {
  const comps: { name: string; value: number; weight: number }[] = [];
  const missing: string[] = [];
  const valid = (n: number | null | undefined, lo: number, hi: number): n is number => typeof n === 'number' && Number.isFinite(n) && n >= lo && n <= hi;

  if (valid(c.sleepHours, 0, 24)) comps.push({ name: 'sleep', value: Math.max(0, Math.min(1, c.sleepHours / 8)), weight: WEIGHTS.sleep }); else missing.push('sleep');
  if (valid(c.energy, 1, 5)) comps.push({ name: 'energy', value: (c.energy - 1) / 4, weight: WEIGHTS.energy }); else missing.push('energy');
  if (valid(c.soreness, 1, 5)) comps.push({ name: 'soreness', value: 1 - (c.soreness - 1) / 4, weight: WEIGHTS.soreness }); else missing.push('soreness');

  if (comps.length === 0 && !c.painReported) return { status: 'unknown', confidence: 0, missing, explanation: 'No check-in data yet. You can still train; readiness stays unknown rather than guessed.' };

  const wsum = comps.reduce((a, x) => a + x.weight, 0);
  const score = wsum === 0 ? 0 : Math.round((comps.reduce((a, x) => a + x.value * x.weight, 0) / wsum) * 100);
  const confidence = Math.round(wsum * 100) / 100;
  const label = score >= 70 ? 'high' : score >= 40 ? 'moderate' : 'low';
  const explanation = c.painReported
    ? 'You reported pain. Stop or modify the affected exercise; seek a qualified professional if it persists or is severe.'
    : `Based on ${comps.map((x) => x.name).join(', ')}${missing.length ? ` (missing: ${missing.join(', ')})` : ''}. This is a simple heuristic, not medical advice.`;
  return { status: 'scored', score, label, confidence, missing, components: comps, stopGuidance: Boolean(c.painReported), explanation };
}
