"use server";

import { randomUUID } from "node:crypto";
import { cookies } from "next/headers";
import { refresh } from "next/cache";
import { acceptMyTrainerLink, ApiError, endMyTrainerLink, isUuid, type TrainerLink } from "@/lib/api";

export type ActionError = {
  status: number;
  code: string;
  message: string;
  /** True on a 401 — the session is missing or expired. */
  reauthRequired: boolean;
  /** True on a 409 — the API refused the change, e.g. the link isn't in an actionable state. */
  conflict: boolean;
  /** True on a 401/403/404 — the credential is missing/expired or the link isn't the caller's. */
  accessDenied: boolean;
};

export type ActionResult<T> = { ok: true; value: T } | { ok: false; error: ActionError };

const SESSION_COOKIE = "session";

async function sessionToken(): Promise<string | null> {
  return (await cookies()).get(SESSION_COOKIE)?.value ?? null;
}

function fail(error: ActionError): { ok: false; error: ActionError } {
  return { ok: false, error };
}

const SIGNED_OUT: ActionError = {
  status: 401,
  code: "unauthenticated",
  message: "You need to be signed in to manage trainer links.",
  reauthRequired: true,
  conflict: false,
  accessDenied: true,
};

function toActionError(e: unknown): ActionError {
  if (e instanceof ApiError) {
    return {
      status: e.status,
      code: e.code,
      message: e.message,
      reauthRequired: e.status === 401,
      conflict: e.status === 409,
      accessDenied: e.status === 401 || e.status === 403 || e.status === 404,
    };
  }
  return {
    status: 0,
    code: "unavailable",
    message: "The trainer service could not be reached. Try again in a moment.",
    reauthRequired: false,
    conflict: false,
    accessDenied: false,
  };
}

/**
 * Accepts a pending trainer invite. `shareDetails` is the client's consent flag
 * for per-session workout detail — it never covers progress photos or body
 * measurements, and only the client can set it.
 */
export async function acceptTrainerInvite(linkId: unknown, shareDetails: unknown): Promise<ActionResult<TrainerLink>> {
  // Action arguments are client-controlled: validate before trusting them.
  if (!isUuid(linkId)) {
    return fail({
      status: 422,
      code: "validation_failed",
      message: "Missing or invalid link id.",
      reauthRequired: false,
      conflict: false,
      accessDenied: false,
    });
  }
  if (shareDetails !== undefined && typeof shareDetails !== "boolean") {
    return fail({
      status: 422,
      code: "validation_failed",
      message: "share_details must be a boolean.",
      reauthRequired: false,
      conflict: false,
      accessDenied: false,
    });
  }
  const token = await sessionToken();
  if (!token) return fail(SIGNED_OUT);
  try {
    const res = await acceptMyTrainerLink(token, { linkId, shareDetails }, randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return fail(toActionError(e));
  }
}

/**
 * Ends an active trainer link — or declines a pending invite, which is the same
 * 'ended' transition. Either party can end a link; ending is terminal history.
 */
export async function endTrainerLink(linkId: unknown): Promise<ActionResult<TrainerLink>> {
  if (!isUuid(linkId)) {
    return fail({
      status: 422,
      code: "validation_failed",
      message: "Missing or invalid link id.",
      reauthRequired: false,
      conflict: false,
      accessDenied: false,
    });
  }
  const token = await sessionToken();
  if (!token) return fail(SIGNED_OUT);
  try {
    const res = await endMyTrainerLink(token, linkId, randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return fail(toActionError(e));
  }
}
