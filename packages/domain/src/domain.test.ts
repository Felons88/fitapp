import { describe, expect, it } from 'vitest';
import { compare, consistency, localDate, muscleRecoveryMap, nutritionTargets, recoveryWorkout, readiness, recommendProgression, validateResult, weekStart, type LoggedSet } from './index.js';

const sets = (session: string, reps: number[], kg: number, rpe: number | null = 7): LoggedSet[] => reps.map((r) => ({ sessionId: session, weightKg: kg, reps: r, rpe }));
const target = { repMin: 8, repMax: 12 };

describe('progression (F17)', () => {
  it('has no suggestion without data', () => expect(recommendProgression([], target).action).toBe('insufficient_data'));
  it('holds after a single session', () => expect(recommendProgression(sets('a', [12, 12, 12], 60), target).action).toBe('hold'));
  it('increases by a bounded step after two top-of-range sessions at moderate effort', () => {
    const r = recommendProgression([...sets('a', [12, 12, 12], 60), ...sets('b', [12, 12, 12], 60)], target);
    expect(r).toMatchObject({ action: 'increase', weightKg: 62.5, confidence: 'high' });
  });
  it('never increases after a pain report', () => {
    const r = recommendProgression([...sets('a', [12, 12, 12], 60), ...sets('b', [12, 12, 12], 60)], target, { painReported: true });
    expect(r.action).toBe('hold');
    expect(r.reason).toMatch(/pain/i);
  });
  it('does not increase when effort is missing or too high', () => {
    expect(recommendProgression([...sets('a', [12, 12, 12], 60, null), ...sets('b', [12, 12, 12], 60, null)], target).action).toBe('hold');
    expect(recommendProgression([...sets('a', [12, 12, 12], 60, 9.5), ...sets('b', [12, 12, 12], 60, 9.5)], target).action).toBe('hold');
  });
  it('suggests a bounded decrease (max 5%) when reps fall below range', () => {
    const r = recommendProgression([...sets('a', [8, 8, 8], 100), ...sets('b', [5, 4, 5], 100)], target);
    expect(r.action).toBe('decrease');
    if (r.action === 'decrease') expect(r.weightKg).toBeGreaterThanOrEqual(95);
  });
  it('ignores bodyweight sets and is deterministic', () => {
    const h = [...sets('a', [12, 12, 12], 60), ...sets('b', [12, 12, 12], 60), { sessionId: 'c', weightKg: null, reps: 20 }];
    expect(recommendProgression(h, target)).toEqual(recommendProgression(h, target));
  });
});

describe('nutrition (F33)', () => {
  const base = { age: 30, sex: 'male' as const, weightKg: 80, heightCm: 180, activity: 'moderate' as const, goal: 'maintain' as const };
  it('matches the Mifflin-St Jeor reference value', () => {
    const r = nutritionTargets(base);
    expect(r.status).toBe('estimate');
    if (r.status === 'estimate') { expect(r.bmr).toBe(1780); expect(r.tdee).toBe(Math.round(1780 * 1.55)); expect(r.proteinG).toBe(144); }
  });
  it('bounds deficits and applies a calorie floor', () => {
    const lose = nutritionTargets({ ...base, goal: 'lose' });
    if (lose.status === 'estimate') expect(lose.tdee - lose.kcal).toBeLessThanOrEqual(500);
    const tiny = nutritionTargets({ age: 60, sex: 'female', weightKg: 45, heightCm: 150, activity: 'sedentary', goal: 'lose' });
    if (tiny.status === 'estimate') { expect(tiny.kcal).toBeGreaterThanOrEqual(1200); expect(tiny.notes.join(' ')).toMatch(/minimum/); }
  });
  it('declines for minors, pregnancy and medical restrictions without returning numbers', () => {
    for (const x of [{ age: 16 }, { pregnantOrNursing: true }, { medicalRestriction: true }]) {
      const r = nutritionTargets({ ...base, ...x });
      expect(r.status).toBe('refer_professional');
      expect(JSON.stringify(r)).not.toMatch(/kcal/);
    }
  });
  it('rejects implausible input', () => {
    expect(nutritionTargets({ ...base, weightKg: 10 })).toEqual({ status: 'invalid_input', field: 'weightKg' });
    expect(nutritionTargets({ ...base, age: Number.NaN })).toEqual({ status: 'invalid_input', field: 'age' });
  });
});

describe('readiness (F38)', () => {
  it('is unknown without data rather than guessed', () => expect(readiness({}).status).toBe('unknown'));
  it('scores transparently and reports confidence for missing signals', () => {
    const full = readiness({ sleepHours: 8, energy: 5, soreness: 1 });
    expect(full).toMatchObject({ status: 'scored', score: 100, label: 'high', confidence: 1, missing: [] });
    const partial = readiness({ sleepHours: 4 });
    expect(partial).toMatchObject({ status: 'scored', score: 50, confidence: 0.4, missing: ['energy', 'soreness'] });
  });
  it('pain overrides score with stop guidance', () => {
    const r = readiness({ sleepHours: 8, energy: 5, soreness: 1, painReported: true });
    expect(r).toMatchObject({ stopGuidance: true });
    expect(r.explanation).toMatch(/stop or modify/i);
  });
  it('ignores out-of-range input', () => expect(readiness({ sleepHours: 99, energy: 9 }).status).toBe('unknown'));
});

describe('consistency (F42)', () => {
  const tz = 'America/New_York';
  it('uses local calendar days, including late-evening workouts', () => {
    expect(localDate('2026-03-09T03:30:00Z', tz)).toBe('2026-03-08');
    expect(weekStart('2026-03-08')).toBe('2026-03-02');
  });
  it('counts distinct days across a DST change correctly', () => {
    // DST starts 2026-03-08 in New York; workouts on Sat 7, Sun 8 (after the change), Mon 9
    const r = consistency({ completedAt: ['2026-03-07T15:00:00Z', '2026-03-08T15:00:00Z', '2026-03-08T22:00:00Z', '2026-03-09T15:00:00Z'], timeZone: tz, weeklyTarget: 1, today: '2026-03-09T16:00:00Z', weeks: 2 });
    expect(r.weeks[0]).toMatchObject({ weekStart: '2026-03-09', completedDays: 1 });
    expect(r.weeks[1]).toMatchObject({ weekStart: '2026-03-02', completedDays: 2 });
  });
  it('does not break the streak for an in-progress week or an excused week', () => {
    const done = (d: string) => `${d}T15:00:00Z`;
    const completedAt = [done('2026-02-17'), done('2026-02-19'), done('2026-03-03'), done('2026-03-05')];
    const r = consistency({ completedAt, timeZone: 'UTC', weeklyTarget: 2, today: '2026-03-10T12:00:00Z', weeks: 4, excusedWeeks: ['2026-02-23'] });
    expect(r.weeks[0]!.completedDays).toBe(0); // current week just started
    expect(r.streakWeeks).toBe(2); // Mar 2 week + Feb 16 week, Feb 23 excused
  });
  it('breaks the streak after a missed full week', () => {
    const r = consistency({ completedAt: ['2026-03-03T10:00:00Z', '2026-03-05T10:00:00Z'], timeZone: 'UTC', weeklyTarget: 2, today: '2026-03-17T12:00:00Z', weeks: 4 });
    expect(r.streakWeeks).toBe(0);
  });
  it('returns a clean zero report for empty history', () => {
    const r = consistency({ completedAt: [], timeZone: 'UTC', weeklyTarget: 2, today: '2026-03-10T12:00:00Z', weeks: 4 });
    expect(r.streakWeeks).toBe(0);
    expect(r.weeks).toHaveLength(4);
    expect(r.weeks.every((w) => w.completedDays === 0 && !w.met && !w.excused)).toBe(true);
  });
  it('attributes the same instant to different ISO weeks across timezones', () => {
    // 2026-03-09T04:00Z is Monday Mar 9 in UTC but Sunday Mar 8 (21:00 PDT) in Los Angeles.
    const at = ['2026-03-09T04:00:00Z'];
    const utc = consistency({ completedAt: at, timeZone: 'UTC', weeklyTarget: 1, today: '2026-03-10T12:00:00Z', weeks: 2 });
    const la = consistency({ completedAt: at, timeZone: 'America/Los_Angeles', weeklyTarget: 1, today: '2026-03-10T12:00:00Z', weeks: 2 });
    expect(utc.weeks[0]).toMatchObject({ weekStart: '2026-03-09', completedDays: 1 });
    expect(utc.weeks[1]!.completedDays).toBe(0);
    expect(la.weeks[0]).toMatchObject({ weekStart: '2026-03-09', completedDays: 0 });
    expect(la.weeks[1]).toMatchObject({ weekStart: '2026-03-02', completedDays: 1 });
  });
  it('counts a current week toward the streak once its target is already met', () => {
    const r = consistency({ completedAt: ['2026-03-09T12:00:00Z', '2026-03-03T12:00:00Z'], timeZone: 'UTC', weeklyTarget: 1, today: '2026-03-10T12:00:00Z', weeks: 4 });
    expect(r.streakWeeks).toBe(2); // current week (Mar 9) met + prior week (Mar 2) met
  });
});

describe('assessments (F30)', () => {
  it('validates against protocol bounds and unknown codes', () => {
    expect(validateResult({ protocol: 'pushup_max', value: 42 })).toEqual({ ok: true });
    expect(validateResult({ protocol: 'pushup_max', value: 999 }).ok).toBe(false);
    expect(validateResult({ protocol: 'burpee_test', value: 10 }).ok).toBe(false);
  });
  it('baseline on first result, compares same protocol only', () => {
    const h = [{ protocol: 'pushup_max', value: 20 }, { protocol: 'plank_hold', value: 60 }, { protocol: 'pushup_max', value: 25 }];
    expect(compare(h, 'pushup_max')).toMatchObject({ status: 'compared', delta: 5, improved: true });
    expect(compare(h.slice(0, 1), 'pushup_max')).toEqual({ status: 'baseline', protocol: 'pushup_max', value: 20 });
    expect(compare(h, 'sit_reach').status).toBe('invalid');
  });
  it('flags fatigued comparisons', () => {
    const c = compare([{ protocol: 'plank_hold', value: 90 }, { protocol: 'plank_hold', value: 80, conditions: { fatigued: true } }], 'plank_hold');
    expect(c).toMatchObject({ improved: false });
    if (c.status === 'compared') expect(c.caveat).toMatch(/fatigued/i);
  });
});

describe('muscle recovery map (F37)', () => {
  it('fresh muscle with no load is recovered; recent load is fatigued', () => {
    const r = muscleRecoveryMap({ loads: [{ muscle: 'quads', sets: 6, hoursAgo: 12 }] });
    const q = r.muscles.find((m) => m.muscle === 'quads')!;
    expect(q.status).toBe('fatigued');
    expect(q.basis).toContain('6 sets');
    expect(r.muscles.find((m) => m.muscle === 'core')!.status).toBe('recovered');
    expect(r.disclaimer).toMatch(/estimate/i);
  });
  it('recovers as hours pass; soreness lowers score', () => {
    const r = muscleRecoveryMap({ loads: [{ muscle: 'chest', sets: 4, hoursAgo: 80 }], perMuscleSoreness: { chest: 4 } });
    const c = r.muscles.find((m) => m.muscle === 'chest')!;
    expect(c.score).toBeLessThan(100);
    expect(c.basis).toContain('soreness 4/5');
    const fresh = muscleRecoveryMap({ loads: [{ muscle: 'back', sets: 4, hoursAgo: 200 }] });
    expect(fresh.muscles.find((m) => m.muscle === 'back')!.status).toBe('recovered');
  });
  it('high soreness alone marks recovering without load', () => {
    const r = muscleRecoveryMap({ loads: [], soreness: 5 });
    expect(r.muscles.every((m) => m.status === 'recovering')).toBe(true);
  });
});

describe('recovery workout generator (F40)', () => {
  const cat = [
    { id: 'e1', name: 'Squat', muscles: [{ muscle: 'quads' as const, role: 'primary' as const }] },
    { id: 'e2', name: 'Row', muscles: [{ muscle: 'back' as const, role: 'primary' as const }, { muscle: 'biceps' as const, role: 'secondary' as const }] },
    { id: 'e3', name: 'Curl', muscles: [{ muscle: 'biceps' as const, role: 'primary' as const }] },
    { id: 'e4', name: 'Plank', muscles: [{ muscle: 'core' as const, role: 'primary' as const }] },
  ];
  const map = muscleRecoveryMap({ loads: [{ muscle: 'quads', sets: 8, hoursAgo: 10 }] });
  it('excludes exercises whose primary muscles are fatigued', () => {
    const r = recoveryWorkout(map, cat);
    expect(r.exercises.map((e) => e.id)).not.toContain('e1');
    expect(r.skippedMuscles).toContain('quads');
    expect(r.exercises.map((e) => e.id)).toEqual(expect.arrayContaining(['e2', 'e3', 'e4']));
  });
  it('returns honest empty result when nothing is eligible', () => {
    const r = recoveryWorkout(muscleRecoveryMap({ loads: [{ muscle: 'core', sets: 6, hoursAgo: 2 }] }), [cat[3]!]);
    expect(r.exercises).toHaveLength(0);
    expect(r.notes[0]).toMatch(/rest|mobility/i);
  });
});
