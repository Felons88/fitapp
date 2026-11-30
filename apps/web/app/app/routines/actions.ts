"use server";

import { randomUUID } from "node:crypto";
import { cookies } from "next/headers";
import { refresh } from "next/cache";
import {
  ApiError,
  copyRoutine as apiCopyRoutine,
  createRoutine as apiCreateRoutine,
  deleteRoutine as apiDeleteRoutine,
  isUuid,
  parseRoutineExerciseList,
  parseRoutineInput,
  parseRoutineName,
  updateRoutine as apiUpdateRoutine,
  type Routine,
  type RoutineExerciseInput,
  type RoutinePatch,
} from "@/lib/api";

export type ActionError = {
  status: number;
  code: string;
  message: string;
  /** True on a 409 — the routine changed since the page loaded (stale If-Match version). */
  conflict: boolean;
};
export type ActionResult<T> = { ok: true; value: T } | { ok: false; error: ActionError };

const SESSION_COOKIE = "session";

const SIGNED_OUT: ActionError = {
  status: 401,
  code: "unauthenticated",
  message: "You need to be signed in to manage routines.",
  conflict: false,
};

function toActionError(e: unknown): ActionError {
  if (e instanceof ApiError) return { status: e.status, code: e.code, message: e.message, conflict: e.status === 409 };
  return { status: 0, code: "unavailable", message: "The routine service could not be reached. Try again in a moment.", conflict: false };
}

function fail(status: number, message: string): { ok: false; error: ActionError } {
  return { ok: false, error: { status, code: "validation_failed", message, conflict: false } };
}

/**
 * Maps an API failure to an ActionResult. On a 409 the displayed data is stale,
 * so we refresh() — the page reloads the current server state and the conflict
 * message explains why the edit didn't apply. Never a blind retry.
 */
function failed(e: unknown): { ok: false; error: ActionError } {
  const error = toActionError(e);
  if (error.conflict) refresh();
  return { ok: false, error };
}

async function sessionToken() {
  return (await cookies()).get(SESSION_COOKIE)?.value;
}

/**
 * Creates a routine. Input is client-controlled — validated server-side before
 * the API call. The fresh routine id, per-exercise row ids and the idempotency
 * key make a retried submit safe.
 */
export async function createRoutine(input: unknown): Promise<ActionResult<Routine>> {
  const parsed = parseRoutineInput(input);
  if (!parsed.ok) return fail(422, parsed.message);
  const token = await sessionToken();
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const exercises: RoutineExerciseInput[] = parsed.value.exercises.map((e) => ({ ...e, id: e.id ?? randomUUID() }));
    const res = await apiCreateRoutine(token, { id: randomUUID(), name: parsed.value.name, exercises }, randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return failed(e);
  }
}

/**
 * Edits a routine: `name`, `archived` and/or `exercises` (the API replaces the
 * whole ordered list when `exercises` is sent). Guarded by the `version` the
 * page last rendered — sent as If-Match. A 409 means the routine changed
 * elsewhere; the page refreshes to current state and the conflict is surfaced,
 * not retried.
 */
export async function updateRoutine(input: unknown): Promise<ActionResult<Routine>> {
  const r = (typeof input === "object" && input !== null ? input : {}) as Record<string, unknown>;
  if (!isUuid(r.id)) return fail(422, "Missing or invalid routine id.");
  if (!Number.isInteger(r.version) || (r.version as number) < 0) {
    return fail(422, "Missing routine version — reload the page and try again.");
  }

  const patch: RoutinePatch = {};
  if (r.name !== undefined) {
    const name = parseRoutineName(r.name);
    if (!name.ok) return fail(422, name.message);
    patch.name = name.value;
  }
  if (r.archived !== undefined) {
    if (typeof r.archived !== "boolean") return fail(422, "archived must be a boolean.");
    patch.archived = r.archived;
  }
  if (r.exercises !== undefined) {
    const exercises = parseRoutineExerciseList(r.exercises);
    if (!exercises.ok) return fail(422, exercises.message);
    patch.exercises = exercises.value;
  }
  if (Object.keys(patch).length === 0) {
    return fail(422, "Nothing to update — send a name, archived flag or exercise list.");
  }

  const token = await sessionToken();
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await apiUpdateRoutine(token, r.id, patch, r.version as number, randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return failed(e);
  }
}

/** Deletes a routine, guarded by If-Match like the edit path. */
export async function deleteRoutine(input: unknown): Promise<ActionResult<{ id: string; deleted: true }>> {
  const r = (typeof input === "object" && input !== null ? input : {}) as Record<string, unknown>;
  if (!isUuid(r.id)) return fail(422, "Missing or invalid routine id.");
  if (!Number.isInteger(r.version) || (r.version as number) < 0) {
    return fail(422, "Missing routine version — reload the page and try again.");
  }

  const token = await sessionToken();
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await apiDeleteRoutine(token, r.id, r.version as number, randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return failed(e);
  }
}

/**
 * Copies a routine into a new row. The fresh copy id plus idempotency key make
 * a retried click safe. `name` is optional — the API defaults to "<name> (copy)".
 */
export async function copyRoutine(input: unknown): Promise<ActionResult<Routine>> {
  const r = (typeof input === "object" && input !== null ? input : {}) as Record<string, unknown>;
  if (!isUuid(r.id)) return fail(422, "Missing or invalid routine id.");
  let name: string | undefined;
  if (r.name !== undefined) {
    const parsed = parseRoutineName(r.name);
    if (!parsed.ok) return fail(422, parsed.message);
    name = parsed.value;
  }

  const token = await sessionToken();
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await apiCopyRoutine(token, r.id, { id: randomUUID(), ...(name !== undefined ? { name } : {}) }, randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return failed(e);
  }
}
