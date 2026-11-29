import { describe, expect, it } from 'vitest';
import { estimated1rm, progressionSeries, weeklyVolume } from './analytics.js';
import { analyzeConsistency } from './consistencyAnalysis.js';
import { recommendRest } from './restCoach.js';

const S = (o: object) => ({ exerciseId: 'sq', performedAt: '2026-01-05T10:00:00Z', reps: 5, weight: 100, unit: 'kg' as const, ...o });

describe('F23 progression', () => {
  it('e1RM: Epley, null on bad input', () => {
    expect(estimated1rm(100, 5)).toBeCloseTo(116.67, 1);
    expect(estimated1rm(100, 1)).toBe(100);
    expect(estimated1rm(null, 5)).toBeNull();
    expect(estimated1rm(100, 0)).toBeNull();
  });
  it('series keeps best e1RM per day, chronological, lb-normalized', () => {
    const pts = progressionSeries([
      S({ performedAt: '2026-01-06T08:00:00Z', weight: 100 }),
      S({ performedAt: '2026-01-05T10:00:00Z', weight: 220, unit: 'lb' }),
      S({ performedAt: '2026-01-05T11:00:00Z', weight: 95 }),
      S({ exerciseId: 'other', weight: 999 }),
    ], 'sq');
    expect(pts).toHaveLength(2);
    expect(pts[0]!.date).toBe('2026-01-05');
    expect(pts[0]!.bestWeightKg).toBeCloseTo(99.8, 0); // 220lb in kg beats 95kg
    expect(pts[1]!.e1rm).toBeCloseTo(116.7, 0);
  });
});

describe('F24 weekly volume', () => {
  it('buckets sets into ISO weeks with kg-normalized volume', () => {
    const v = weeklyVolume([
      S({ performedAt: '2026-01-05T10:00:00Z' }),           // Mon Jan 5
      S({ performedAt: '2026-01-07T10:00:00Z', reps: 10 }), // same week
      S({ performedAt: '2026-01-12T10:00:00Z', weight: 50 }), // next week
    ]);
    expect(v).toHaveLength(2);
    expect(v[0]).toMatchObject({ weekStart: '2026-01-05', sets: 2, totalReps: 15, volumeKg: 1500 });
    expect(v[1]).toMatchObject({ weekStart: '2026-01-12', sets: 1, volumeKg: 250 });
  });
});

describe('F07 consistency', () => {
  it('steady reps score high; erratic reps flag tempo/depth', () => {
    const steady = analyzeConsistency(Array.from({ length: 5 }, () => ({ durationMs: 2000, minAngle: 100, confidence: 0.9 })));
    expect(steady.score).toBe(100);
    const erratic = analyzeConsistency([
      { durationMs: 1000, minAngle: 90, confidence: 0.9 },
      { durationMs: 3000, minAngle: 130, confidence: 0.9 },
      { durationMs: 800, minAngle: 85, confidence: 0.9 },
      { durationMs: 4000, minAngle: 140, confidence: 0.9 },
    ]);
    expect(erratic.score!).toBeLessThan(60);
    expect(erratic.flags.join()).toMatch(/tempo|depth/);
  });
  it('excludes low-confidence reps and abstains under 3', () => {
    const r = analyzeConsistency([
      { durationMs: 1000, minAngle: 90, confidence: 0.3 },
      { durationMs: 1000, minAngle: 90, confidence: 0.8 },
    ]);
    expect(r.score).toBeNull();
    expect(r.flags.join()).toContain('excluded');
    expect(r.provisional).toBe(true);
  });
});

describe('F08 rest coach', () => {
  it('goal-based defaults, compound bonus, RPE adjustments', () => {
    expect(recommendRest({ goal: 'strength', isCompound: true }).recommendedSec).toBe(240);
    expect(recommendRest({ goal: 'hypertrophy' }).recommendedSec).toBe(90);
    expect(recommendRest({ goal: 'strength', isCompound: true, rpe: 9.5 }).recommendedSec).toBe(300);
    expect(recommendRest({ goal: 'fat_loss', rpe: 5 }).recommendedSec).toBe(45);
    expect(recommendRest({ goal: 'general' }).source).toBe('deterministic');
  });
});
