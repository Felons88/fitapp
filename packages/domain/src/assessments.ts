export type AssessmentProtocol = {
  code: string;
  name: string;
  metric: 'reps' | 'seconds' | 'cm';
  direction: 'higher' | 'lower';
  min: number;
  max: number;
  instructions: string;
};

/** Approved benchmark protocols (F30). Fixed catalog — comparisons are only valid within one protocol. */
export const PROTOCOLS: AssessmentProtocol[] = [
  { code: 'pushup_max', name: 'Max push-ups', metric: 'reps', direction: 'higher', min: 0, max: 300, instructions: 'Full range push-ups to technical failure, one set, rested.' },
  { code: 'plank_hold', name: 'Plank hold', metric: 'seconds', direction: 'higher', min: 0, max: 3600, instructions: 'Elbow plank until form breaks.' },
  { code: 'sit_reach', name: 'Sit and reach', metric: 'cm', direction: 'higher', min: -30, max: 60, instructions: 'Standard sit-and-reach box measurement.' },
];

export const getProtocol = (code: string) => PROTOCOLS.find((p) => p.code === code);

export type AssessmentResult = { protocol: string; value: number; conditions?: { fatigued?: boolean; notes?: string } };
export type Comparison =
  | { status: 'baseline'; protocol: string; value: number }
  | { status: 'compared'; protocol: string; latest: number; previous: number; delta: number; improved: boolean; caveat: string | null }
  | { status: 'invalid'; reason: string };

export function validateResult(r: AssessmentResult): { ok: true } | { ok: false; reason: string } {
  const p = getProtocol(r.protocol);
  if (!p) return { ok: false, reason: `Unknown protocol '${r.protocol}'` };
  if (!Number.isFinite(r.value) || r.value < p.min || r.value > p.max) return { ok: false, reason: `Value must be ${p.min}–${p.max} ${p.metric}` };
  return { ok: true };
}

/** Compares only same-protocol results. Returns latest vs previous with direction-aware improvement.
 *  Different-protocol comparison is rejected — benchmarks aren't cross-comparable. */
export function compare(history: AssessmentResult[], protocol: string): Comparison {
  const p = getProtocol(protocol);
  if (!p) return { status: 'invalid', reason: `Unknown protocol '${protocol}'` };
  const mine = history.filter((h) => h.protocol === protocol);
  if (mine.length === 0) return { status: 'invalid', reason: 'No results for this protocol' };
  const latest = mine[mine.length - 1]!;
  if (mine.length === 1) return { status: 'baseline', protocol, value: latest.value };
  const previous = mine[mine.length - 2]!.value;
  const delta = latest.value - previous;
  const improved = p.direction === 'higher' ? delta > 0 : delta < 0;
  const caveat = latest.conditions?.fatigued || mine[mine.length - 2]!.conditions?.fatigued ? 'One or both results were recorded while fatigued — comparison is weaker.' : null;
  return { status: 'compared', protocol, latest: latest.value, previous, delta, improved, caveat };
}
