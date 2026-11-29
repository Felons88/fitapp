import { z } from 'zod';
import { IsoTime, Uuid, Version } from './common.js';

// ---- F14 custom routine management ----
// The routine spec (features/F12) names the logical entities `routines` and
// `routine_exercises` — a flat, ordered exercise list. The plans ->
// plan_days -> plan_exercises tree (migration 0004) models multi-day programs
// and already backs /v1/plans, so routines get dedicated tables
// (supabase/migrations/20261128000010_routines_subs.sql).

const exerciseFields = {
  exercise_id: Uuid,
  target_sets: z.number().int().min(1).max(20),
  rep_min: z.number().int().min(1).max(100),
  rep_max: z.number().int().min(1).max(100),
  rest_seconds: z.number().int().min(0).max(900).default(90),
};
const repRange = (v: { rep_min: number; rep_max: number }) => v.rep_max >= v.rep_min;
const repRangeMsg = { message: 'rep_max must be >= rep_min', path: ['rep_max'] };

export const RoutineExerciseInput = z.object({ id: Uuid, ...exerciseFields }).strict().refine(repRange, repRangeMsg);
// On PATCH the whole list is replaced; omitted ids get fresh server-side uuids.
export const RoutineExercisePatch = z.object({ id: Uuid.optional(), ...exerciseFields }).strict().refine(repRange, repRangeMsg);

export const CreateRoutine = z
  .object({ id: Uuid, name: z.string().trim().min(1).max(80), exercises: z.array(RoutineExerciseInput).max(30).default([]) })
  .strict()
  .openapi('CreateRoutine');

export const PatchRoutine = z
  .object({
    name: z.string().trim().min(1).max(80).optional(),
    archived: z.boolean().optional(),
    exercises: z.array(RoutineExercisePatch).max(30).optional(),
  })
  .strict()
  .refine((v) => Object.keys(v).length > 0, 'at least one field required')
  .openapi('PatchRoutine');

export const CopyRoutine = z.object({ id: Uuid, name: z.string().trim().min(1).max(80).optional() }).strict().openapi('CopyRoutine');

export const RoutineExercise = z
  .object({ id: Uuid, exercise_id: Uuid, position: z.number().int(), target_sets: z.number().int(), rep_min: z.number().int(), rep_max: z.number().int(), rest_seconds: z.number().int() })
  .strict();

export const Routine = z
  .object({ id: Uuid, name: z.string(), archived: z.boolean(), version: Version, exercises: z.array(RoutineExercise) })
  .strict()
  .openapi('Routine');

// ---- F16 smart exercise substitutions ----

export const SubstituteReason = z.enum(['equipment', 'injury', 'preference']);

export const SubstitutesQuery = z.object({ reason: SubstituteReason.optional() }).strict();

export const ExerciseSubstitute = z
  .object({ id: Uuid, exercise_id: Uuid, name: z.string(), reason_code: SubstituteReason, note: z.string().nullable(), provisional: z.boolean() })
  .strict()
  .openapi('ExerciseSubstitute');

export const SubstituteEntry = z.object({ to_exercise_id: Uuid, reason_code: SubstituteReason.optional() }).strict().openapi('SubstituteEntry');

export const PlanExerciseEntry = z
  .object({
    id: Uuid, plan_day_id: Uuid, exercise_id: Uuid, position: z.number().int(),
    target_sets: z.number().int(), rep_min: z.number().int(), rep_max: z.number().int(), rest_seconds: z.number().int(), version: Version,
  })
  .strict()
  .openapi('PlanExerciseEntry');

export const SubstitutionResult = z
  .object({
    entry: PlanExerciseEntry,
    substitution: z
      .object({ id: Uuid, plan_exercise_id: Uuid, from_exercise_id: Uuid, to_exercise_id: Uuid, reason_code: SubstituteReason, created_at: IsoTime })
      .strict(),
  })
  .strict()
  .openapi('SubstitutionResult');
