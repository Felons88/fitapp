export type LoggedSet = { sessionId: string; weightKg: number | null; reps: number; rpe?: number | null };
export type Target = { repMin: number; repMax: number };
export type Recommendation =
  | { action: 'increase'; weightKg: number; reason: string; confidence: 'medium' | 'high' }
  | { action: 'hold'; weightKg: number | null; reason: string; confidence: 'low' | 'medium' }
  | { action: 'decrease'; weightKg: number; reason: string; confidence: 'low' | 'medium' }
  | { action: 'insufficient_data'; weightKg: null; reason: string; confidence: 'low' };

const round = (kg: number, step = 1.25) => Math.round(kg / step) * step;
const MAX_STEP_PCT = 0.05;

/**
 * F17: a bounded, explainable suggestion. It never applies a change by itself; the user accepts or rejects.
 * Never recommends an increase after a pain report. Uses only the two most recent comparable sessions.
 */
export function recommendProgression(history: LoggedSet[], target: Target, opts: { painReported?: boolean } = {}): Recommendation {
  const loaded = history.filter((s) => s.weightKg !== null && s.weightKg > 0 && s.reps > 0);
  const sessions = [...new Set(loaded.map((s) => s.sessionId))].slice(-2);
  if (sessions.length === 0) return { action: 'insufficient_data', weightKg: null, reason: 'No completed loaded sets yet. Log a session to get a suggestion.', confidence: 'low' };

  const bySession = sessions.map((id) => loaded.filter((s) => s.sessionId === id));
  const last = bySession[bySession.length - 1]!;
  const top = Math.max(...last.map((s) => s.weightKg!));
  const working = last.filter((s) => s.weightKg === top);

  if (opts.painReported) return { action: 'hold', weightKg: top, reason: 'You reported pain, so no increase is suggested. Consider a lighter variation or rest, and see a qualified professional if it persists.', confidence: 'medium' };

  const withEffort = working.filter((s) => s.rpe != null);
  const belowMin = working.filter((s) => s.reps < target.repMin).length;
  if (belowMin >= Math.ceil(working.length / 2)) {
    const cut = round(top * (1 - MAX_STEP_PCT));
    return { action: 'decrease', weightKg: Math.max(cut, 0), reason: `At least half of your top-weight sets were under ${target.repMin} reps. A small reduction (max 5%) may help you hit the target range.`, confidence: working.length >= 3 ? 'medium' : 'low' };
  }

  const hitTop = (sets: LoggedSet[]) => sets.length > 0 && sets.every((s) => s.reps >= target.repMax);
  if (sessions.length < 2) return { action: 'hold', weightKg: top, reason: 'One session is not enough to recommend an increase. Repeat this weight once more.', confidence: 'low' };
  if (withEffort.length < Math.ceil(working.length / 2)) return { action: 'hold', weightKg: top, reason: 'Effort (RPE) was not reported for most sets, so an increase cannot be justified. Add RPE to your next session.', confidence: 'low' };

  const prev = bySession[0]!.filter((s) => s.weightKg === top);
  const avgRpe = withEffort.reduce((a, s) => a + (s.rpe ?? 0), 0) / withEffort.length;
  if (hitTop(working) && hitTop(prev) && avgRpe <= 8) {
    const raw = top * MAX_STEP_PCT;
    const step = Math.min(Math.max(round(raw), 1.25), 5);
    return { action: 'increase', weightKg: top + step, reason: `You reached ${target.repMax} reps on every top-weight set in two sessions at an average effort of RPE ${avgRpe.toFixed(1)}. Suggested +${step} kg.`, confidence: working.length >= 3 ? 'high' : 'medium' };
  }
  return { action: 'hold', weightKg: top, reason: 'Keep this weight until you reach the top of the rep range on all sets at moderate effort.', confidence: 'medium' };
}
