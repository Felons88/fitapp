import { z } from 'zod';
import { IsoTime, Uuid, Version } from './common.js';

// ---- F29 weekly AI performance reports ----

/** ISO week Monday, YYYY-MM-DD. */
export const WeekStart = z
  .string()
  .regex(/^\d{4}-\d{2}-\d{2}$/)
  .refine((s) => !Number.isNaN(Date.parse(s)), { message: 'must be a valid calendar date' });

export const ReportSource = z.enum(['deterministic', 'ai_assisted']);

export const TopExercise = z
  .object({ exercise_id: Uuid, name: z.string(), sets: z.number().int().nonnegative(), reps: z.number().int().nonnegative(), volume_kg: z.number().nonnegative() })
  .strict();

export const WeeklyMetrics = z
  .object({
    week_start: WeekStart,
    workouts: z.number().int().nonnegative(),
    sets: z.number().int().nonnegative(),
    reps: z.number().int().nonnegative(),
    volume_kg: z.number().nonnegative(),
    streak_weeks: z.number().int().nonnegative(),
    pr_count: z.number().int().nonnegative(),
    top_exercises: z.array(TopExercise),
  })
  .strict();

/** narrative is null until an AI-assisted pipeline writes one — clients render metrics-only. */
export const WeeklyReport = z
  .object({
    id: Uuid,
    owner_id: Uuid,
    week_start: WeekStart,
    metrics: WeeklyMetrics,
    narrative: z.string().nullable(),
    source: ReportSource,
    generated_at: IsoTime,
    version: Version,
  })
  .strict()
  .openapi('WeeklyReport');

export const WeeklyReportQuery = z
  .object({ limit: z.coerce.number().int().min(1).max(50).default(20), offset: z.coerce.number().int().min(0).default(0) })
  .strict();

/** Empty body generates the last completed ISO week; week_start pins a specific completed week. */
export const GenerateWeeklyReport = z.object({ week_start: WeekStart.optional() }).strict();
