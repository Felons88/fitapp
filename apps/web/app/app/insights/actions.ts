"use server";

import { randomUUID } from "node:crypto";
import { cookies } from "next/headers";
import { refresh } from "next/cache";
import {
  ApiError,
  parseCheckinInput,
  parseSuggestInput,
  submitRecoveryCheckin,
  suggestProgression,
  type CheckinResponse,
  type ProgressionSuggestion,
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
  message: "You need to be signed in to record a check-in.",
  conflict: false,
};

function toActionError(e: unknown): ActionError {
  if (e instanceof ApiError) return { status: e.status, code: e.code, message: e.message, conflict: e.status === 409 };
  return { status: 0, code: "unavailable", message: "The RepSense service could not be reached. Try again in a moment.", conflict: false };
}

/**
 * Records (or updates — same local_date upserts) today's readiness check-in and
 * returns the API's readiness heuristic. `local_date` comes from the client
 * (its timezone today); all signals are validated against the CheckIn contract.
 */
export async function submitCheckin(input: unknown): Promise<ActionResult<CheckinResponse>> {
  const parsed = parseCheckinInput(input);
  if (!parsed.ok) {
    return { ok: false, error: { status: 422, code: "validation_failed", message: parsed.message, conflict: false } };
  }
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await submitRecoveryCheckin(token, { id: randomUUID(), ...parsed.value }, randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}

/**
 * Asks the API for a bounded progression suggestion on one exercise. Advisory
 * only — the returned `reason` and `disclaimer` are rendered verbatim, never
 * applied automatically.
 */
export async function getSuggestion(input: unknown): Promise<ActionResult<ProgressionSuggestion>> {
  const parsed = parseSuggestInput(input);
  if (!parsed.ok) {
    return { ok: false, error: { status: 422, code: "validation_failed", message: parsed.message, conflict: false } };
  }
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) {
    return { ok: false, error: { ...SIGNED_OUT, message: "You need to be signed in to get a suggestion." } };
  }
  try {
    const res = await suggestProgression(token, parsed.value);
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}
