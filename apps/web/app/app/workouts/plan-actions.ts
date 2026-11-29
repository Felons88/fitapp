"use server";

import { randomUUID } from "node:crypto";
import { cookies } from "next/headers";
import { refresh } from "next/cache";
import {
  ApiError,
  isSubstituteReason,
  isUuid,
  listExerciseSubstitutes,
  substitutePlanExercise,
  type ExerciseSubstitute,
  type SubstitutionResult,
} from "@/lib/api";

export type ActionError = {
  status: number;
  code: string;
  message: string;
  /** True on a 409 — the plan changed since the page loaded (stale version). */
  conflict: boolean;
};
export type ActionResult<T> = { ok: true; value: T } | { ok: false; error: ActionError };

const SESSION_COOKIE = "session";

const SIGNED_OUT: ActionError = {
  status: 401,
  code: "unauthenticated",
  message: "You need to be signed in to change a plan.",
  conflict: false,
};

function toActionError(e: unknown): ActionError {
  if (e instanceof ApiError) return { status: e.status, code: e.code, message: e.message, conflict: e.status === 409 };
  return { status: 0, code: "unavailable", message: "The RepSense service could not be reached. Try again in a moment.", conflict: false };
}

/**
 * Loads the published substitution rules for one plan exercise when the Swap
 * control is opened. Read-only; the exercise id is validated before use.
 */
export async function getSubstitutes(exerciseId: string): Promise<ActionResult<ExerciseSubstitute[]>> {
  if (!isUuid(exerciseId)) {
    return { ok: false, error: { status: 422, code: "validation_failed", message: "Invalid exercise id.", conflict: false } };
  }
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await listExerciseSubstitutes(token, exerciseId);
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}

/**
 * Swaps one plan entry for an allowed substitute. If-Match carries the PLAN
 * version rendered with the row — the API bumps it server-side, so a stale
 * render returns 409 `conflict` and the caller reloads the plan rather than
 * forcing the swap.
 */
export async function swapPlanExercise(input: unknown): Promise<ActionResult<SubstitutionResult>> {
  const r = (typeof input === "object" && input !== null ? input : {}) as Record<string, unknown>;
  if (!isUuid(r.planId) || !isUuid(r.entryId)) {
    return { ok: false, error: { status: 422, code: "validation_failed", message: "Missing or invalid plan entry.", conflict: false } };
  }
  if (!isUuid(r.toExerciseId)) {
    return { ok: false, error: { status: 422, code: "validation_failed", message: "Pick a substitute exercise.", conflict: false } };
  }
  if (!Number.isInteger(r.version) || (r.version as number) < 0) {
    return { ok: false, error: { status: 422, code: "validation_failed", message: "Missing plan version — reload the page and try again.", conflict: false } };
  }
  if (r.reasonCode !== undefined && !isSubstituteReason(r.reasonCode)) {
    return { ok: false, error: { status: 422, code: "validation_failed", message: "Invalid substitution reason.", conflict: false } };
  }
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await substitutePlanExercise(
      token,
      r.planId,
      r.entryId,
      r.toExerciseId,
      r.version as number,
      randomUUID(),
      r.reasonCode as ExerciseSubstitute["reason_code"] | undefined,
    );
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}
