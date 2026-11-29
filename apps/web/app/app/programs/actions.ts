"use server";

import { randomUUID } from "node:crypto";
import { cookies } from "next/headers";
import { refresh } from "next/cache";
import {
  ApiError,
  enrollProgram,
  getProgramTemplate,
  isUuid,
  transitionProgramEnrollment,
  type ProgramDetail,
  type ProgramEnrollment,
} from "@/lib/api";

export type ActionError = {
  status: number;
  code: string;
  message: string;
  /** True on a 409 — duplicate active enrollment, stale version or non-active enrollment. */
  conflict: boolean;
};
export type ActionResult<T> = { ok: true; value: T } | { ok: false; error: ActionError };

const SESSION_COOKIE = "session";

const SIGNED_OUT: ActionError = {
  status: 401,
  code: "unauthenticated",
  message: "You need to be signed in to manage programs.",
  conflict: false,
};

function toActionError(e: unknown): ActionError {
  if (e instanceof ApiError) return { status: e.status, code: e.code, message: e.message, conflict: e.status === 409 };
  return { status: 0, code: "unavailable", message: "The RepSense service could not be reached. Try again in a moment.", conflict: false };
}

/**
 * Loads one template's detail (program days + exercises) when a catalog row is
 * expanded. Read-only; the id is validated before use.
 */
export async function getProgramDetail(templateId: string): Promise<ActionResult<ProgramDetail>> {
  if (!isUuid(templateId)) {
    return { ok: false, error: { status: 422, code: "validation_failed", message: "Invalid program id.", conflict: false } };
  }
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await getProgramTemplate(token, templateId);
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}

/**
 * Enrolls in a published template. The fresh enrollment id plus idempotency key
 * make a retried submit safe. The API returns 409 when an active enrollment for
 * this template already exists — surfaced as `conflict` with the API's message.
 */
export async function enrollInProgram(templateId: string): Promise<ActionResult<ProgramEnrollment>> {
  if (!isUuid(templateId)) {
    return { ok: false, error: { status: 422, code: "validation_failed", message: "Invalid program id.", conflict: false } };
  }
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await enrollProgram(token, templateId, randomUUID(), randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}

/**
 * Ends an active enrollment ('completed' or 'dropped'), guarded by If-Match on
 * the enrollment version the UI last read. A 409 means the enrollment changed
 * elsewhere — the caller reloads rather than forcing the transition.
 */
export async function transitionEnrollment(input: unknown): Promise<ActionResult<ProgramEnrollment>> {
  const r = (typeof input === "object" && input !== null ? input : {}) as Record<string, unknown>;
  if (!isUuid(r.id)) {
    return { ok: false, error: { status: 422, code: "validation_failed", message: "Missing or invalid enrollment id.", conflict: false } };
  }
  if (!Number.isInteger(r.version) || (r.version as number) < 0) {
    return { ok: false, error: { status: 422, code: "validation_failed", message: "Missing enrollment version — reload the page and try again.", conflict: false } };
  }
  if (r.to !== "completed" && r.to !== "dropped") {
    return { ok: false, error: { status: 422, code: "validation_failed", message: "Transition must be 'completed' or 'dropped'.", conflict: false } };
  }
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await transitionProgramEnrollment(token, r.id, r.to, r.version as number, randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}
