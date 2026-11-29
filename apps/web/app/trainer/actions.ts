"use server";

import { randomUUID } from "node:crypto";
import { cookies } from "next/headers";
import { refresh } from "next/cache";
import { ApiError, inviteTrainerClient, isUuid, type TrainerLink } from "@/lib/api";

export type ActionError = {
  status: number;
  code: string;
  message: string;
  /** True on a 401 — the session is missing or expired. */
  reauthRequired: boolean;
  /** True on a 409 — the API refused the change, e.g. a live link with that client already exists. */
  conflict: boolean;
  /** True on a 401/403/404 — the credential is missing, expired, lacks the trainer role or the link isn't visible. */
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

const ACCESS_DENIED: ActionError = {
  status: 403,
  code: "forbidden",
  message: "Trainer portal requires a trainer account — sign in with an account that has the trainer role.",
  reauthRequired: false,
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
 * Sends a client invite: creates a pending trainer_clients link keyed by a fresh
 * pair id and idempotency key, so a retry (double-click, flaky network) replays
 * the stored response rather than inserting twice. The link stays pending until
 * the client accepts it from their own account — a trainer cannot activate it.
 */
export async function inviteClient(clientId: unknown): Promise<ActionResult<TrainerLink>> {
  // Action arguments are client-controlled: validate before trusting them.
  if (!isUuid(clientId)) {
    return fail({
      status: 422,
      code: "validation_failed",
      message: "Client id must be a UUID — paste the client's user id exactly.",
      reauthRequired: false,
      conflict: false,
      accessDenied: false,
    });
  }
  const token = await sessionToken();
  if (!token) return fail({ ...ACCESS_DENIED, status: 401, code: "unauthenticated", reauthRequired: true });
  try {
    const res = await inviteTrainerClient(token, clientId, randomUUID(), randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return fail(toActionError(e));
  }
}
