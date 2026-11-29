import { z } from 'zod';
import { Uuid, IsoTime, Version } from './common.js';

export const WeightUnit = z.enum(['kg', 'lb']);
export const SetSource = z.enum(['manual', 'voice', 'camera']);

export const CreateWorkout = z
  .object({ id: Uuid, title: z.string().trim().min(1).max(120), started_at: IsoTime, plan_day_id: Uuid.optional() })
  .strict()
  .openapi('CreateWorkout');

export const PatchWorkout = z
  .object({ title: z.string().trim().min(1).max(120).optional(), ended_at: IsoTime.optional(), status: z.enum(['active', 'paused', 'completed', 'abandoned']).optional() })
  .strict()
  .refine((v) => Object.keys(v).length > 0, 'at least one field required')
  .openapi('PatchWorkout');

export const ConfirmSet = z
  .object({
    id: Uuid,
    exercise_id: Uuid,
    set_index: z.number().int().min(0).max(99),
    reps: z.number().int().min(0).max(500),
    weight: z.number().min(0).max(1000).nullable(),
    unit: WeightUnit,
    rpe: z.number().min(1).max(10).nullable().optional(),
    source: SetSource,
    performed_at: IsoTime,
  })
  .strict()
  .refine((v) => v.weight !== null || v.unit !== undefined, 'unit required')
  .openapi('ConfirmSet');

export const Workout = z
  .object({ id: Uuid, owner_id: Uuid, title: z.string(), status: z.enum(['active', 'paused', 'completed', 'abandoned']), started_at: IsoTime, ended_at: IsoTime.nullable(), version: Version })
  .strict()
  .openapi('Workout');

export const WorkoutSet = z
  .object({ id: Uuid, workout_id: Uuid, exercise_id: Uuid, set_index: z.number().int(), reps: z.number().int(), weight: z.number().nullable(), unit: WeightUnit, rpe: z.number().nullable(), source: SetSource, version: Version })
  .strict()
  .openapi('WorkoutSet');
