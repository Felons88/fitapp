import { z } from 'zod';
import { Uuid, Version } from './common.js';

// ---- F19 specialized career training ----
//
// source_label/source_version carry attribution for official test standards.
// null source_label means "general conditioning, not an official standard" —
// clients must not imply qualification the catalog does not claim.

export const ProgramCareerArea = z.enum(['military', 'firefighting', 'law_enforcement', 'general_tactical']);
export const ProgramLevel = z.enum(['beginner', 'intermediate', 'advanced']);
export const ProgramEnrollmentStatus = z.enum(['active', 'completed', 'dropped']);

export const ProgramExercise = z
  .object({
    name: z.string(),
    sets: z.number().int().positive(),
    reps: z.number().int().positive(),
    equipment: z.string(),
  })
  .strict()
  .openapi('ProgramExercise');

export const ProgramTemplate = z
  .object({
    id: Uuid,
    slug: z.string(),
    title: z.string(),
    career_area: ProgramCareerArea,
    description: z.string(),
    source_label: z.string().nullable(),
    source_version: z.string().nullable(),
    weeks: z.number().int().positive(),
    level: ProgramLevel,
    version: Version,
  })
  .strict()
  .openapi('ProgramTemplate');

export const ProgramDay = z
  .object({
    id: Uuid,
    week: z.number().int().positive(),
    day_index: z.number().int().nonnegative(),
    title: z.string(),
    exercises: z.array(ProgramExercise),
  })
  .strict()
  .openapi('ProgramDay');

export const ProgramDetail = ProgramTemplate.extend({ days: z.array(ProgramDay) }).openapi('ProgramDetail');

export const ProgramEnroll = z.object({ id: Uuid }).strict().openapi('ProgramEnroll');

export const ProgramEnrollment = z
  .object({
    id: Uuid,
    owner_id: Uuid,
    template_id: Uuid,
    plan_id: Uuid.nullable(),
    status: ProgramEnrollmentStatus,
    started_on: z.string(),
    version: Version,
  })
  .strict()
  .openapi('ProgramEnrollment');
