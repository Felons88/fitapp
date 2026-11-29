"use server";

import { randomUUID } from "node:crypto";
import { cookies } from "next/headers";
import { refresh } from "next/cache";
import { ApiError, isAppRole, setAdminUserRole, type AdminRoleResult } from "@/lib/api";

export type ActionError = {
  status: number;
  code: string;
  message: string;
  /** True when the API rejected the call because the admin session is too old (re-authentication required). */
  reauthRequired: boolean;
  /** True on a 409 — the API refused the change, e.g. demoting the last admin. */
  conflict: boolean;
  /** True on a 401/403 — the credential is missing, expired or lacks the admin role. */
  accessDenied: boolean;
};

export type ActionResult<T> = { ok: true; value: T } | { ok: false; error: ActionError };

const ADMIN_COOKIE = "rs_admin";
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

async function adminToken(): Promise<string | null> {
  return (await cookies()).get(ADMIN_COOKIE)?.value ?? null;
}

function fail(error: ActionError): { ok: false; error: ActionError } {
  return { ok: false, error };
}

const ACCESS_DENIED: ActionError = {
  status: 403,
  code: "forbidden",
  message: "Admin access required — sign in with an admin account.",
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
      reauthRequired: e.reauthRequired,
      conflict: e.status === 409,
      accessDenied: e.status === 401 || e.status === 403,
    };
  }
  return {
    status: 0,
    code: "unavailable",
    message: "The admin service could not be reached. Try again in a moment.",
    reauthRequired: false,
    conflict: false,
    accessDenied: false,
  };
}

/**
 * Grants `role` to the target account ('member' revokes all elevated roles).
 * The API requires a sign-in from the last 15 minutes for role changes and
 * refuses to demote the last admin; both surface as honest errors here.
 */
export async function setUserRole(userId: unknown, role: unknown): Promise<ActionResult<AdminRoleResult>> {
  // Action arguments are client-controlled: validate before trusting them.
  if (typeof userId !== "string" || !UUID_RE.test(userId)) {
    return fail({ status: 422, code: "validation_failed", message: "Missing or invalid user id.", reauthRequired: false, conflict: false, accessDenied: false });
  }
  if (!isAppRole(role)) {
    return fail({ status: 422, code: "validation_failed", message: "Role must be one of member, trainer, admin or support.", reauthRequired: false, conflict: false, accessDenied: false });
  }
  const token = await adminToken();
  if (!token) return fail(ACCESS_DENIED);
  try {
    const res = await setAdminUserRole(token, userId, role, randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    const err = toActionError(e);
    // The API enforces a recent-auth window on role changes; surface that distinctly.
    if (err.status === 401) err.reauthRequired = true;
    return fail(err);
  }
}
