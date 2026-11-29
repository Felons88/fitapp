"use server";

import { randomUUID } from "node:crypto";
import { cookies } from "next/headers";
import { refresh } from "next/cache";
import {
  ApiError,
  DeviceToken,
  NotificationPreferences,
  getNotificationPreferences,
  parseNotificationPreferencesPut,
  putNotificationPreferences,
  registerNotificationDevice,
  revokeNotificationDevice,
} from "@/lib/api";

export type ActionError = {
  status: number;
  code: string;
  message: string;
  /** True when the API rejected the call because the session is too old (re-authentication required). */
  reauthRequired: boolean;
  /**
   * True on a 409 optimistic-concurrency conflict — someone changed the
   * preferences since the page loaded. The client should reload the latest
   * version before saving again.
   */
  conflict: boolean;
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
  message: "You need to be signed in to change notification settings.",
  reauthRequired: false,
  conflict: false,
};

function toActionError(e: unknown): ActionError {
  if (e instanceof ApiError) {
    return { status: e.status, code: e.code, message: e.message, reauthRequired: e.reauthRequired, conflict: e.status === 409 };
  }
  return {
    status: 0,
    code: "unavailable",
    message: "The notifications service could not be reached. Try again in a moment.",
    reauthRequired: false,
    conflict: false,
  };
}

/** Re-read the current effective preferences — used by the client to recover from a 409. */
export async function loadPreferences(): Promise<ActionResult<NotificationPreferences>> {
  const token = await sessionToken();
  if (!token) return fail(SIGNED_OUT);
  try {
    const res = await getNotificationPreferences(token);
    return { ok: true, value: res.data };
  } catch (e) {
    return fail(toActionError(e));
  }
}

/**
 * Full-replace save of notification preferences. `ifMatchVersion` must be the
 * version the client last saw; `0` creates the row. A stale version surfaces as
 * a 409 conflict telling the client to reload the latest preferences first.
 */
export async function savePreferences(prefs: unknown, ifMatchVersion: unknown): Promise<ActionResult<NotificationPreferences>> {
  if (typeof ifMatchVersion !== "number" || !Number.isInteger(ifMatchVersion) || ifMatchVersion < 0) {
    return fail({
      status: 422,
      code: "validation_failed",
      message: "Missing or invalid preferences version.",
      reauthRequired: false,
      conflict: false,
    });
  }
  const parsed = parseNotificationPreferencesPut(prefs);
  if (!parsed.ok) {
    return fail({ status: 422, code: "validation_failed", message: parsed.message, reauthRequired: false, conflict: false });
  }
  const token = await sessionToken();
  if (!token) return fail(SIGNED_OUT);
  try {
    const res = await putNotificationPreferences(token, parsed.value, ifMatchVersion);
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    const err = toActionError(e);
    if (err.conflict) {
      err.message =
        "These notification settings were changed in another session or tab. Reload the latest version, then re-apply your changes.";
    }
    return fail(err);
  }
}

/**
 * Registers this browser for push notifications. Web push isn't wired up in
 * this alpha — there is no service worker producing a real PushSubscription —
 * so the action registers an honest sandbox token that exercises the
 * device-registry contract end to end.
 */
export async function registerDevice(): Promise<ActionResult<DeviceToken>> {
  const token = await sessionToken();
  if (!token) return fail(SIGNED_OUT);
  try {
    const res = await registerNotificationDevice(token, `web-sandbox-${randomUUID()}`);
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return fail(toActionError(e));
  }
}

/** Revokes a previously registered device token (soft delete server-side). */
export async function unregisterDevice(deviceToken: unknown): Promise<ActionResult<DeviceToken>> {
  if (typeof deviceToken !== "string" || deviceToken.length < 1 || deviceToken.length > 512) {
    return fail({ status: 422, code: "validation_failed", message: "Missing or invalid device token.", reauthRequired: false, conflict: false });
  }
  const token = await sessionToken();
  if (!token) return fail(SIGNED_OUT);
  try {
    const res = await revokeNotificationDevice(token, deviceToken);
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return fail(toActionError(e));
  }
}
