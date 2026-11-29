/** F07: movement-consistency analysis over counted reps (provisional thresholds). */
export interface RepSample { durationMs: number; minAngle: number; confidence: number }

export interface ConsistencyReport {
  reps: number;
  tempoCv: number | null;      // coefficient of variation of rep duration
  romCv: number | null;        // CV of bottom-position angle
  meanConfidence: number;
  score: number | null;        // 0..100, null when too little data to judge
  flags: string[];
  provisional: true;
}

function cv(xs: number[]): number | null {
  if (xs.length < 3) return null;
  const mean = xs.reduce((a, b) => a + b, 0) / xs.length;
  if (mean === 0) return null;
  const sd = Math.sqrt(xs.reduce((a, b) => a + (b - mean) ** 2, 0) / xs.length);
  return sd / mean;
}

export function analyzeConsistency(reps: RepSample[]): ConsistencyReport {
  const usable = reps.filter((r) => r.confidence >= 0.5);
  const flags: string[] = [];
  const tempoCv = cv(usable.map((r) => r.durationMs));
  const romCv = cv(usable.map((r) => r.minAngle));
  const meanConf = usable.length ? usable.reduce((a, r) => a + r.confidence, 0) / usable.length : 0;
  if (reps.length - usable.length > 0) flags.push(`${reps.length - usable.length} rep(s) excluded — low tracking confidence`);

  let score: number | null = null;
  if (usable.length < 3) {
    flags.push('too few confident reps to judge consistency');
  } else {
    // Provisional scoring: 100 minus weighted variation penalties. NOT validated —
    // thresholds are placeholders pending labeled-clip evaluation (ai/11-evaluation.md).
    const t = tempoCv ?? 0, r = romCv ?? 0;
    score = Math.max(0, Math.min(100, Math.round(100 - t * 150 - r * 120)));
    if (t > 0.25) flags.push('tempo varies a lot between reps');
    if (r > 0.2) flags.push('depth varies between reps');
  }
  return { reps: usable.length, tempoCv, romCv, meanConfidence: Math.round(meanConf * 100) / 100, score, flags, provisional: true };
}
