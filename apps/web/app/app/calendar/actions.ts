"use server";

import { randomUUID } from "node:crypto";
import { cookies } from "next/headers";
import { refresh } from "next/cache";
import {
  ApiError,
  deleteCalendarSession,
  isDateOnly,
  isUuid,
  patchCalendarSession,
  parseScheduleInput,
  scheduleCalendarSession,
  type ScheduledSession,
} from "@/lib/api";

export type ActionError = {
  status: number;
  code: string;
  message: string;
  /** True on a 409 — the entry changed since the page loaded (stale version or no longer 'planned'). */
  conflict: boolean;
};
export type ActionResult<T> = { ok: true; value: T } | { ok: false; error: ActionError };

const SESSION_COOKIE = "session";

const SIGNED_OUT: ActionError = {
  status: 401,
  code: "unauthenticated",
  message: "You need to be signed in to change your calendar.",
  conflict: false,
};

function toActionError(e: unknown): ActionError {
  if (e instanceof ApiError) return { status: e.status, code: e.code, message: e.message, conflict: e.status === 409 };
  return { status: 0, code: "unavailable", message: "The calendar service could not be reached. Try again in a moment.", conflict: false };
}

function fail(message: string): { ok: false; error: ActionError } {
  return { ok: false, error: { status: 422, code: "validation_failed", message, conflict: false } };
}

function entryRef(input: unknown): { ok: true; id: string; version: number } | { ok: false; error: ActionError } {
  const r = (typeof input === "object" && input !== null ? input : {}) as Record<string, unknown>;
  if (!isUuid(r.id)) return { ok: false, error: { status: 422, code: "validation_failed", message: "Missing or invalid entry id.", conflict: false } };
  if (!Number.isInteger(r.version) || (r.version as number) < 0) {
    return { ok: false, error: { status: 422, code: "validation_failed", message: "Missing entry version — reload the page and try again.", conflict: false } };
  }
  return { ok: true, id: r.id, version: r.version as number };
}

/**
 * Schedules a 'planned' session (title + date). The fresh row id plus
 * idempotency key make a retried submit safe — no duplicate schedule entries.
 */
export async function scheduleSession(input: unknown): Promise<ActionResult<ScheduledSession>> {
  const parsed = parseScheduleInput(input);
  if (!parsed.ok) return fail(parsed.message);
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await scheduleCalendarSession(token, { id: randomUUID(), ...parsed.value }, randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}

/** Marks a 'planned' entry skipped — final; the API won't allow edits afterwards. */
export async function skipSession(input: unknown): Promise<ActionResult<ScheduledSession>> {
  const ref = entryRef(input);
  if (!ref.ok) return ref;
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await patchCalendarSession(token, ref.id, { status: "skipped" }, ref.version);
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}

/** Moves a 'planned' entry to a new local_date (status 'rescheduled' + the new date, per the API contract). */
export async function rescheduleSession(input: unknown): Promise<ActionResult<ScheduledSession>> {
  const ref = entryRef(input);
  if (!ref.ok) return ref;
  const r = (typeof input === "object" && input !== null ? input : {}) as Record<string, unknown>;
  if (!isDateOnly(r.local_date)) return fail("Pick a valid date to move the session to.");
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await patchCalendarSession(token, ref.id, { status: "rescheduled", local_date: r.local_date }, ref.version);
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}

/** Deletes a 'planned' entry, guarded by If-Match. The API refuses to delete anything else. */
export async function deleteScheduled(input: unknown): Promise<ActionResult<{ id: string; deleted: true }>> {
  const ref = entryRef(input);
  if (!ref.ok) return ref;
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await deleteCalendarSession(token, ref.id, ref.version);
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}
