"use server";

import { randomUUID } from "node:crypto";
import { cookies } from "next/headers";
import { refresh } from "next/cache";
import {
  ApiError,
  createAssessment,
  deleteAssessment,
  isUuid,
  listAssessmentProtocols,
  parseAssessmentInput,
  type AssessmentProtocolList,
  type AssessmentResult,
} from "@/lib/api";

export type ActionError = {
  status: number;
  code: string;
  message: string;
  conflict: boolean;
};
export type ActionResult<T> = { ok: true; value: T } | { ok: false; error: ActionError };

const SESSION_COOKIE = "session";

const SIGNED_OUT: ActionError = {
  status: 401,
  code: "unauthenticated",
  message: "You need to be signed in to record an assessment.",
  conflict: false,
};

function toActionError(e: unknown): ActionError {
  if (e instanceof ApiError) return { status: e.status, code: e.code, message: e.message, conflict: e.status === 409 };
  return { status: 0, code: "unavailable", message: "The RepSense service could not be reached. Try again in a moment.", conflict: false };
}

function fail(message: string): { ok: false; error: ActionError } {
  return { ok: false, error: { status: 422, code: "validation_failed", message, conflict: false } };
}

/**
 * Logs one assessment result. Input is re-validated against the live protocol
 * catalog (so range checks match the API), then POSTed with a fresh row id —
 * which the API also stores as client_operation_id — plus an Idempotency-Key,
 * making a retried submit safe.
 */
export async function logResult(input: unknown): Promise<ActionResult<AssessmentResult>> {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  let catalog: AssessmentProtocolList;
  try {
    catalog = (await listAssessmentProtocols(token)).data;
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
  const parsed = parseAssessmentInput(input, catalog.protocols);
  if (!parsed.ok) return fail(parsed.message);
  try {
    const res = await createAssessment(token, { id: randomUUID(), ...parsed.value }, randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}

/** Deletes one logged result by id. 404 means it was already gone. */
export async function deleteResult(resultId: string): Promise<ActionResult<{ id: string; deleted: true }>> {
  if (!isUuid(resultId)) {
    return { ok: false, error: { status: 422, code: "validation_failed", message: "Missing or invalid result id.", conflict: false } };
  }
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await deleteAssessment(token, resultId, randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}
