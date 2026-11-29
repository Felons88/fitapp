import { z } from 'zod';
import { Uuid, Version } from './common.js';

const PlanExercise = z
  .object({ id: Uuid, exercise_id: Uuid, target_sets: z.number().int().min(1).max(20), rep_min: z.number().int().min(1).max(100), rep_max: z.number().int().min(1).max(100), rest_seconds: z.number().int().min(0).max(900).default(90) })
  .strict()
  .refine((v) => v.rep_max >= v.rep_min, { message: 'rep_max must be >= rep_min', path: ['rep_max'] });

const PlanDay = z.object({ id: Uuid, name: z.string().trim().min(1).max(80), exercises: z.array(PlanExercise).max(20) }).strict();

export const PlanGoal = z.enum(['strength', 'hypertrophy', 'endurance', 'general']);

export const CreatePlan = z.object({ id: Uuid, name: z.string().trim().min(1).max(80), goal: PlanGoal.optional(), days: z.array(PlanDay).min(1).max(14) }).strict().openapi('CreatePlan');
export const PatchPlan = z.object({ name: z.string().trim().min(1).max(80).optional(), goal: PlanGoal.optional(), archived: z.boolean().optional() }).strict().refine((v) => Object.keys(v).length > 0, 'at least one field required').openapi('PatchPlan');

export const Plan = z
  .object({
    id: Uuid, name: z.string(), goal: PlanGoal.nullable(), archived: z.boolean(), version: Version,
    days: z.array(z.object({ id: Uuid, position: z.number().int(), name: z.string(), exercises: z.array(z.object({ id: Uuid, exercise_id: Uuid, position: z.number().int(), target_sets: z.number().int(), rep_min: z.number().int(), rep_max: z.number().int(), rest_seconds: z.number().int() }).strict()) }).strict()),
  })
  .strict()
  .openapi('Plan');

export const ProgressSummary = z
  .object({
    weekly_volume: z.array(z.object({ week_start: z.string(), sets: z.number().int(), volume_kg: z.number() }).strict()),
    records: z.array(z.object({ exercise_id: Uuid, best_weight_kg: z.number(), best_e1rm_kg: z.number().nullable(), best_set_volume_kg: z.number(), achieved_at: z.string() }).strict()),
  })
  .strict()
  .openapi('ProgressSummary');
