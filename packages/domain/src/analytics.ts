/** F23/F24: strength progression + volume analytics — pure aggregations over confirmed sets. */

export interface ConfirmedSet {
  exerciseId: string;
  performedAt: string; // ISO
  reps: number;
  weight: number | null;
  unit: 'kg' | 'lb';
}

const KG = 2.20462;
const toKg = (w: number, u: 'kg' | 'lb') => (u === 'kg' ? w : w / KG);

/** Epley estimated 1RM; null when unusable (no weight, 0 reps, absurd rep counts). */
export function estimated1rm(weight: number | null, reps: number): number | null {
  if (weight == null || weight <= 0 || reps <= 0 || reps > 36) return null;
  if (reps === 1) return weight;
  return weight * (1 + reps / 30);
}

export interface ProgressPoint { date: string; e1rm: number; bestWeightKg: number; reps: number }

/** F23: best-set e1RM per session date for one exercise, chronological. */
export function progressionSeries(sets: ConfirmedSet[], exerciseId: string): ProgressPoint[] {
  const byDay = new Map<string, ProgressPoint>();
  for (const s of sets.filter((x) => x.exerciseId === exerciseId)) {
    if (s.weight == null) continue;
    const kg = toKg(s.weight, s.unit);
    const e = estimated1rm(s.weight, s.reps);
    if (e == null) continue;
    const date = s.performedAt.slice(0, 10);
    const cur = byDay.get(date);
    if (!cur || e > cur.e1rm) byDay.set(date, { date, e1rm: Math.round(toKg(e, s.unit) * 10) / 10, bestWeightKg: Math.round(kg * 10) / 10, reps: s.reps });
  }
  return [...byDay.values()].sort((a, b) => a.date.localeCompare(b.date));
}

export interface VolumeBucket { weekStart: string; exerciseId: string; sets: number; totalReps: number; volumeKg: number }

function isoWeekStart(date: string): string {
  const d = new Date(`${date}T00:00:00Z`);
  const dow = (d.getUTCDay() + 6) % 7; // Monday=0
  d.setUTCDate(d.getUTCDate() - dow);
  return d.toISOString().slice(0, 10);
}

/** F24: weekly volume per exercise (kg-normalized), chronological. */
export function weeklyVolume(sets: ConfirmedSet[]): VolumeBucket[] {
  const acc = new Map<string, VolumeBucket>();
  for (const s of sets) {
    const week = isoWeekStart(s.performedAt.slice(0, 10));
    const key = `${week}|${s.exerciseId}`;
    const b = acc.get(key) ?? { weekStart: week, exerciseId: s.exerciseId, sets: 0, totalReps: 0, volumeKg: 0 };
    b.sets += 1;
    b.totalReps += s.reps;
    if (s.weight != null) b.volumeKg += toKg(s.weight, s.unit) * s.reps;
    acc.set(key, b);
  }
  return [...acc.values()]
    .map((b) => ({ ...b, volumeKg: Math.round(b.volumeKg) }))
    .sort((a, b) => a.weekStart.localeCompare(b.weekStart) || a.exerciseId.localeCompare(b.exerciseId));
}
