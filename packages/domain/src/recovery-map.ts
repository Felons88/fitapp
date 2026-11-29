export type MuscleGroup = 'chest' | 'back' | 'shoulders' | 'biceps' | 'triceps' | 'quads' | 'hamstrings' | 'glutes' | 'calves' | 'core';
export const MUSCLE_GROUPS: MuscleGroup[] = ['chest', 'back', 'shoulders', 'biceps', 'triceps', 'quads', 'hamstrings', 'glutes', 'calves', 'core'];

export type TrainedLoad = { muscle: MuscleGroup; sets: number; hoursAgo: number };
export type MuscleStatus = 'recovered' | 'recovering' | 'fatigued';
export type MuscleEstimate = { muscle: MuscleGroup; status: MuscleStatus; score: number; basis: string };
export type RecoveryMapInput = { loads: TrainedLoad[]; soreness?: number | null; perMuscleSoreness?: Partial<Record<MuscleGroup, number>> };

// Typical soreness/fatigue decay: fresh~48h, recovering to ~72h, then recovered. ESTIMATE, not a measurement.
const HOURS_RECOVERING = 72;
const HOURS_FATIGUED = 48;

/**
 * F37: transparent heuristic readiness map. Estimated from set volume + recency plus optional soreness
 * check-ins (1-5). Never presented as a measurement — the UI must label it an estimate.
 */
export function muscleRecoveryMap(input: RecoveryMapInput): { muscles: MuscleEstimate[]; disclaimer: string } {
  const byMuscle = new Map<MuscleGroup, { sets: number; hoursAgo: number }>();
  for (const l of input.loads) {
    if (l.sets < 0 || !Number.isFinite(l.sets) || l.hoursAgo < 0) continue;
    const cur = byMuscle.get(l.muscle);
    if (!cur || l.hoursAgo < cur.hoursAgo) byMuscle.set(l.muscle, { sets: cur ? cur.sets + l.sets : l.sets, hoursAgo: l.hoursAgo });
    else cur.sets += l.sets;
  }
  const muscles = MUSCLE_GROUPS.map((muscle) => {
    const load = byMuscle.get(muscle);
    const sore = input.perMuscleSoreness?.[muscle] ?? input.soreness ?? null;
    if (!load) {
      if (sore !== null && sore >= 4) return { muscle, status: 'recovering' as const, score: 50, basis: 'reported soreness' };
      return { muscle, status: 'recovered' as const, score: 100, basis: 'no recent load' };
    }
    let score = Math.min(100, Math.round((load.hoursAgo / HOURS_RECOVERING) * 100));
    if (sore !== null) score = Math.min(score, Math.round(100 - (sore - 1) * 20)); // soreness 1-5 maps to residual readiness
    const status: MuscleStatus = score >= 90 ? 'recovered' : load.hoursAgo < HOURS_FATIGUED || score < 60 ? 'fatigued' : 'recovering';
    const basis = `${load.sets} sets ${Math.round(load.hoursAgo)}h ago${sore !== null ? ` + soreness ${sore}/5` : ''}`;
    return { muscle, status, score, basis };
  });
  return { muscles, disclaimer: 'Estimated from training history and check-ins — not a measurement of recovery.' };
}

export type CatalogExercise = { id: string; name: string; muscles: { muscle: MuscleGroup; role: 'primary' | 'secondary' }[]; difficulty?: string };
export type RecoveryWorkout = { exercises: CatalogExercise[]; skippedMuscles: MuscleGroup[]; notes: string[] };

/**
 * F40: picks catalog exercises whose primary muscles are NOT fatigued (F37 map input), favoring
 * recovered muscles and capping volume. Deterministic — no AI. An exercise is ineligible when ANY
 * of its primary targets is fatigued or it's sore (reported); secondary-on-fatigued is allowed but noted.
 */
export function recoveryWorkout(map: ReturnType<typeof muscleRecoveryMap>, exercises: CatalogExercise[], maxExercises = 5): RecoveryWorkout {
  const status = new Map(map.muscles.map((m) => [m.muscle, m.status]));
  const scored = map.muscles.map((m) => [m.muscle, m.score] as const);
  const soreMap = new Map<MuscleGroup, number>(scored.map(([m, s]) => [m, s]));
  const tired = new Set(map.muscles.filter((m) => m.status === 'fatigued').map((m) => m.muscle));
  const eligible: { ex: CatalogExercise; score: number }[] = [];
  const notes: string[] = [];
  for (const ex of exercises) {
    const prim = ex.muscles.filter((m) => m.role === 'primary').map((m) => m.muscle);
    if (prim.some((m) => tired.has(m))) continue;
    const secHit = ex.muscles.some((m) => m.role === 'secondary' && tired.has(m.muscle));
    const avg = prim.reduce((a, m) => a + (soreMap.get(m) ?? 100), 0) / (prim.length || 1);
    eligible.push({ ex, score: avg - (secHit ? 10 : 0) });
    if (secHit) notes.push(`${ex.name} secondarily targets a fatigued muscle — consider lighter load.`);
  }
  eligible.sort((a, b) => b.score - a.score || a.ex.id.localeCompare(b.ex.id));
  const picked = eligible.slice(0, Math.max(0, maxExercises)).map((x) => x.ex);
  if (!picked.length) notes.push('No eligible exercises while current muscles recover — a rest or mobility day may be best.');
  return { exercises: picked, skippedMuscles: [...tired], notes };
}
