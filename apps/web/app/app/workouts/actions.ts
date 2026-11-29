"use server";

import { cookies } from "next/headers";
import { ApiError } from "@/lib/api";
import { getWorkout, type WorkoutSet } from "@/lib/data";

export type ActionError = { status: number; code: string; message: string };
export type ActionResult<T> = { ok: true; value: T } | { ok: false; error: ActionError };

const SESSION_COOKIE = "session";
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function toActionError(e: unknown): ActionError {
  if (e instanceof ApiError) return { status: e.status, code: e.code, message: e.message };
  return { status: 0, code: "unavailable", message: "The RepSense service could not be reached. Try again in a moment." };
}

/**
 * Loads the confirmed sets for one workout (GET /v1/workouts/:id) when a row is
 * expanded. Re-reads the session cookie server-side; the id is validated
 * before use.
 */
export async function getWorkoutSets(workoutId: string): Promise<ActionResult<WorkoutSet[]>> {
  if (typeof workoutId !== "string" || !UUID_RE.test(workoutId)) {
    return { ok: false, error: { status: 422, code: "validation_failed", message: "Invalid workout id." } };
  }
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) {
    return { ok: false, error: { status: 401, code: "unauthenticated", message: "You need to be signed in to view sets." } };
  }
  try {
    const res = await getWorkout(token, workoutId);
    return { ok: true, value: res.data.sets };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}
