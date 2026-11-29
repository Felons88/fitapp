/** F42: calendar-based consistency. Local-day math via Intl so DST and timezone changes are handled correctly. */

export function localDate(instant: Date | string, timeZone: string): string {
  const parts = new Intl.DateTimeFormat('en-CA', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(new Date(instant));
  const g = (t: string) => parts.find((p) => p.type === t)!.value;
  return `${g('year')}-${g('month')}-${g('day')}`;
}

/** Monday of the ISO week containing the given YYYY-MM-DD (pure calendar arithmetic, no timezone involved). */
export function weekStart(ymd: string): string {
  const [y, m, d] = ymd.split('-').map(Number) as [number, number, number];
  const dt = new Date(Date.UTC(y, m - 1, d));
  const dow = (dt.getUTCDay() + 6) % 7;
  dt.setUTCDate(dt.getUTCDate() - dow);
  return dt.toISOString().slice(0, 10);
}

const addDays = (ymd: string, n: number) => {
  const [y, m, d] = ymd.split('-').map(Number) as [number, number, number];
  return new Date(Date.UTC(y, m - 1, d + n)).toISOString().slice(0, 10);
};

export type WeekSummary = { weekStart: string; completedDays: number; target: number; met: boolean; excused: boolean };

/**
 * Counts distinct local training days per week against a weekly target. Excused weeks (illness, travel,
 * planned rest) neither count nor break the streak. A partial current week never breaks the streak.
 */
export function consistency(opts: { completedAt: (Date | string)[]; timeZone: string; weeklyTarget: number; excusedWeeks?: string[]; today: Date | string; weeks?: number }) {
  const { completedAt, timeZone, weeklyTarget, excusedWeeks = [], today, weeks = 12 } = opts;
  const days = new Set(completedAt.map((t) => localDate(t, timeZone)));
  const currentWeek = weekStart(localDate(today, timeZone));
  const summaries: WeekSummary[] = [];
  for (let i = 0; i < weeks; i++) {
    const ws = addDays(currentWeek, -7 * i);
    const completedDays = [...days].filter((d) => weekStart(d) === ws).length;
    const excused = excusedWeeks.includes(ws);
    summaries.push({ weekStart: ws, completedDays, target: weeklyTarget, met: completedDays >= weeklyTarget, excused });
  }
  let streak = 0;
  for (const [i, w] of summaries.entries()) {
    if (w.excused) continue;
    if (w.met) { streak++; continue; }
    if (i === 0) continue; // current week still in progress
    break;
  }
  return { weeks: summaries, streakWeeks: streak };
}
