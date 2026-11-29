import { z } from 'zod';
import { Uuid, Version } from './common.js';
import { DateOnly } from './body.js';
import { Workout } from './workouts.js';

// ---- F18 workout calendar ----

export const ScheduledStatus = z.enum(['planned', 'completed', 'skipped', 'rescheduled']);

/** Transitions allowed out of 'planned'; completed entries are immutable server-side. */
export const ScheduledTransition = z.enum(['completed', 'skipped', 'rescheduled']);

export const MonthParam = z.string().regex(/^\d{4}-\d{2}$/);

export const ScheduleSession = z
  .object({
    id: Uuid,
    plan_id: Uuid.nullable().optional(),
    local_date: DateOnly,
    title: z.string().trim().min(1).max(120),
    reminder_minutes_before: z.number().int().min(0).max(10080).nullable().optional(),
  })
  .strict()
  .openapi('ScheduleSession');

export const PatchScheduledSession = z
  .object({
    title: z.string().trim().min(1).max(120).optional(),
    local_date: DateOnly.optional(),
    reminder_minutes_before: z.number().int().min(0).max(10080).nullable().optional(),
    status: ScheduledTransition.optional(),
    workout_session_id: Uuid.optional(),
  })
  .strict()
  .refine((v) => Object.keys(v).length > 0, 'at least one field required')
  .openapi('PatchScheduledSession');

export const CalendarQuery = z.object({ month: MonthParam }).strict().openapi('CalendarQuery');

export const ScheduledSession = z
  .object({
    id: Uuid,
    owner_id: Uuid,
    plan_id: Uuid.nullable(),
    workout_session_id: Uuid.nullable(),
    local_date: DateOnly,
    title: z.string(),
    status: ScheduledStatus,
    reminder_minutes_before: z.number().int().nullable(),
    version: Version,
  })
  .strict()
  .openapi('ScheduledSession');

/** Month-window payload; the week view is derived client-side from this data. */
export const CalendarMonth = z
  .object({ month: MonthParam, scheduled: z.array(ScheduledSession), workouts: z.array(Workout) })
  .strict()
  .openapi('CalendarMonth');
