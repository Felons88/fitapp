/**
 * F06: rep-cycle tempo analysis over counted rep timestamps (rep_events.at_ms).
 *
 * Honest scope: rep events only mark when each rep completed, so this measures
 * rep-to-rep cycle time. It does NOT split eccentric/concentric/pause phases —
 * that requires pose streams the server does not store. Muscle-group-agnostic:
 * thresholds are provisional, not validated against labeled clips.
 */

export interface TempoRep { atMs: number; confidence?: number | null }
export interface TempoSet { reps: TempoRep[] }

export interface TempoReport {
  sets: number;                 // sets contributing at least one rep interval
  reps: number;                 // usable rep events
  medianRepMs: number | null;   // median rep-cycle duration across all sets
  tempoCv: number | null;       // coefficient of variation of rep-cycle durations
  perSetMedianMs: number[];     // per-set median cycle time, input order
  phases: null;                 // no eccentric/concentric split from timestamps alone
  flags: string[];
  provisional: true;
}

const MIN_CONFIDENCE = 0.5;
const MAX_GAP_MS = 30_000;    // longer gap almost always means missed reps or a pause, not a 30s rep
const CV_FLAG = 0.25;         // same provisional threshold as F07 consistency
const SLOWDOWN_RATIO = 1.5;   // second half of a set markedly slower than the first half

function median(xs: number[]): number {
  const s = [...xs].sort((a, b) => a - b);
  const m = Math.floor(s.length / 2);
  return s.length % 2 ? s[m]! : (s[m - 1]! + s[m]!) / 2;
}

function cv(xs: number[]): number | null {
  if (xs.length < 3) return null;
  const mean = xs.reduce((a, b) => a + b, 0) / xs.length;
  if (mean === 0) return null;
  const sd = Math.sqrt(xs.reduce((a, b) => a + (b - mean) ** 2, 0) / xs.length);
  return sd / mean;
}

export function analyzeTempo(sets: TempoSet[]): TempoReport {
  const flags: string[] = [];
  const durations: number[] = [];
  const perSetMedianMs: number[] = [];
  let excluded = 0, gaps = 0, slowedSets = 0, repsUsed = 0;

  for (const set of sets) {
    const usable = set.reps
      .filter((r) => r.confidence == null || r.confidence >= MIN_CONFIDENCE)
      .map((r) => r.atMs)
      .sort((a, b) => a - b);
    excluded += set.reps.length - usable.length;
    repsUsed += usable.length;
    const ds: number[] = [];
    for (let i = 1; i < usable.length; i++) {
      const d = usable[i]! - usable[i - 1]!;
      if (d <= 0) continue;
      if (d > MAX_GAP_MS) { gaps++; continue; }
      ds.push(d);
    }
    if (!ds.length) continue;
    durations.push(...ds);
    perSetMedianMs.push(Math.round(median(ds)));
    if (ds.length >= 4) {
      const half = Math.floor(ds.length / 2);
      if (median(ds.slice(half)) > median(ds.slice(0, half)) * SLOWDOWN_RATIO) slowedSets++;
    }
  }

  if (excluded > 0) flags.push(`${excluded} rep(s) excluded — low tracking confidence`);
  if (gaps > 0) flags.push(`${gaps} gap(s) over ${MAX_GAP_MS / 1000}s treated as rest or missed reps, not rep time`);

  const tempoCv = cv(durations);
  if (durations.length < 3) {
    flags.push('too few timed reps to judge tempo');
  } else {
    if (tempoCv !== null && tempoCv > CV_FLAG) flags.push('tempo varies a lot between reps');
    if (slowedSets > 0) flags.push(`${slowedSets} set(s) where later reps slowed noticeably — possible fatigue`);
  }

  return {
    sets: perSetMedianMs.length,
    reps: repsUsed,
    medianRepMs: durations.length ? Math.round(median(durations)) : null,
    tempoCv: tempoCv === null ? null : Math.round(tempoCv * 1000) / 1000,
    perSetMedianMs,
    phases: null,
    flags,
    provisional: true,
  };
}
