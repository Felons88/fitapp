import { z } from 'zod';

/**
 * F02/F09: structured tool contracts for the voice/AI coach. These are the ONLY
 * mutations the coach may request; every one maps to an existing API route and is
 * executed by the client under the user's session — the model never gets credentials,
 * never touches the DB directly, and ambiguous mutations require user confirmation.
 */

export const ToolLogSet = z.object({
  exercise_id: z.string().uuid(),
  set_index: z.number().int().min(0).max(50),
  reps: z.number().int().min(1).max(200),
  weight: z.number().min(0).max(2000).nullable(),
  unit: z.enum(['kg', 'lb']),
  rpe: z.number().min(1).max(10).nullable(),
}).strict();

export const ToolStartWorkout = z.object({
  title: z.string().min(1).max(120),
  plan_id: z.string().uuid().nullable(),
}).strict();

export const ToolAdjustRest = z.object({
  seconds: z.number().int().min(15).max(900),
}).strict();

export const ToolSuggestSubstitution = z.object({
  exercise_id: z.string().uuid(),
  reason: z.enum(['pain', 'equipment', 'fatigue', 'preference']),
}).strict();

export const ToolEndWorkout = z.object({
  workout_id: z.string().uuid(),
  notes: z.string().max(500).nullable(),
}).strict();

export const TOOL_NAMES = ['log_set', 'start_workout', 'adjust_rest', 'suggest_substitution', 'end_workout', 'read_history', 'explain_exercise'] as const;
export type ToolName = (typeof TOOL_NAMES)[number];

export const TOOL_SCHEMAS: Record<ToolName, z.ZodType | null> = {
  log_set: ToolLogSet,
  start_workout: ToolStartWorkout,
  adjust_rest: ToolAdjustRest,
  suggest_substitution: ToolSuggestSubstitution,
  end_workout: ToolEndWorkout,
  read_history: null,     // read-only; server provides the slice
  explain_exercise: null, // read-only
};

/** A coach tool call as the model emits it. `requiresConfirmation` is computed
 * server/client-side: any write tool call needs explicit user confirmation. */
export const ToolCall = z.object({
  tool: z.enum(TOOL_NAMES),
  args: z.unknown(),
}).strict();
export type ToolCall = z.infer<typeof ToolCall>;

export const WRITE_TOOLS: ReadonlySet<ToolName> = new Set(['log_set', 'start_workout', 'adjust_rest', 'end_workout']);

/** Validate a tool call against its schema; write tools always require confirmation. */
export function validateToolCall(call: ToolCall): { ok: true; args: unknown; requiresConfirmation: boolean } | { ok: false; error: string } {
  const schema = TOOL_SCHEMAS[call.tool];
  const requiresConfirmation = WRITE_TOOLS.has(call.tool);
  if (!schema) return { ok: true, args: {}, requiresConfirmation };
  const r = schema.safeParse(call.args);
  if (!r.success) return { ok: false, error: r.error.issues.map((i) => `${i.path.join('.')}: ${i.message}`).join('; ') };
  return { ok: true, args: r.data, requiresConfirmation };
}
