"use server";

import { randomUUID } from "node:crypto";
import { cookies } from "next/headers";
import {
  ApiError,
  ConsentPurpose,
  ConsentState,
  DataExport,
  DeletionStatus,
  deletionConfirmed,
  fetchExport,
  isConsentPurpose,
  recordConsent,
  requestDeletion,
} from "@/lib/api";

export type ActionError = {
  status: number;
  code: string;
  message: string;
  /** True when the API rejected the call because the session is too old (re-authentication required). */
  reauthRequired: boolean;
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
  message: "You need to be signed in to change privacy settings.",
  reauthRequired: false,
};

function toActionError(e: unknown): ActionError {
  if (e instanceof ApiError) {
    return { status: e.status, code: e.code, message: e.message, reauthRequired: e.reauthRequired };
  }
  return { status: 0, code: "unavailable", message: "The privacy service could not be reached. Try again in a moment.", reauthRequired: false };
}

export async function setConsent(purpose: ConsentPurpose, granted: boolean): Promise<ActionResult<ConsentState>> {
  // Action arguments are client-controlled: validate before trusting them.
  if (!isConsentPurpose(purpose) || typeof granted !== "boolean") {
    return fail({ status: 422, code: "validation_failed", message: "Unknown consent purpose.", reauthRequired: false });
  }
  const token = await sessionToken();
  if (!token) return fail(SIGNED_OUT);
  try {
    const res = await recordConsent(token, purpose, granted, randomUUID());
    return { ok: true, value: res.data };
  } catch (e) {
    return fail(toActionError(e));
  }
}

export async function exportMyData(): Promise<ActionResult<DataExport>> {
  const token = await sessionToken();
  if (!token) return fail(SIGNED_OUT);
  try {
    const res = await fetchExport(token);
    return { ok: true, value: res.data };
  } catch (e) {
    return fail(toActionError(e));
  }
}

export async function requestAccountDeletion(confirmation: string): Promise<ActionResult<DeletionStatus>> {
  if (typeof confirmation !== "string" || !deletionConfirmed(confirmation)) {
    return fail({ status: 422, code: "validation_failed", message: 'Type DELETE to confirm account deletion.', reauthRequired: false });
  }
  const token = await sessionToken();
  if (!token) {
    return fail({ status: 401, code: "unauthenticated", message: "You need to be signed in to delete your account.", reauthRequired: true });
  }
  try {
    const res = await requestDeletion(token, randomUUID());
    return { ok: true, value: res.data };
  } catch (e) {
    const err = toActionError(e);
    // The API enforces a recent-auth window on deletions; surface that distinctly.
    if (err.status === 401) err.reauthRequired = true;
    return fail(err);
  }
}
