"use server";

import { randomUUID } from "node:crypto";
import { cookies } from "next/headers";
import { refresh } from "next/cache";
import {
  ApiError,
  createJournalEntry,
  deleteJournalEntry,
  isUuid,
  parseJournalBody,
  parseJournalEntryInput,
  updateJournalEntry,
  type JournalEntry,
} from "@/lib/api";

export type ActionError = {
  status: number;
  code: string;
  message: string;
  /** True on a 409 — the entry changed since the page loaded (stale If-Match version). */
  conflict: boolean;
};
export type ActionResult<T> = { ok: true; value: T } | { ok: false; error: ActionError };

const SESSION_COOKIE = "session";

const SIGNED_OUT: ActionError = {
  status: 401,
  code: "unauthenticated",
  message: "You need to be signed in to use the journal.",
  conflict: false,
};

function toActionError(e: unknown): ActionError {
  if (e instanceof ApiError) return { status: e.status, code: e.code, message: e.message, conflict: e.status === 409 };
  return { status: 0, code: "unavailable", message: "The journal service could not be reached. Try again in a moment.", conflict: false };
}

function fail(status: number, message: string): { ok: false; error: ActionError } {
  return { ok: false, error: { status, code: "validation_failed", message, conflict: false } };
}

/**
 * Creates a private journal entry. Input is client-controlled — validated
 * server-side before the API call. The fresh row id plus idempotency key make
 * a retried submit safe.
 */
export async function createEntry(input: unknown): Promise<ActionResult<JournalEntry>> {
  const parsed = parseJournalEntryInput(input);
  if (!parsed.ok) return fail(422, parsed.message);
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await createJournalEntry(token, { id: randomUUID(), ...parsed.value }, randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}

/**
 * Edits an entry's body, guarded by the `version` the page last rendered —
 * sent to the API as If-Match. A 409 means the entry changed elsewhere since
 * the page loaded; the UI then asks for a reload rather than overwriting.
 */
export async function updateEntry(input: unknown): Promise<ActionResult<JournalEntry>> {
  const r = (typeof input === "object" && input !== null ? input : {}) as Record<string, unknown>;
  if (!isUuid(r.id)) return fail(422, "Missing or invalid entry id.");
  if (!Number.isInteger(r.version) || (r.version as number) < 0) return fail(422, "Missing entry version — reload the page and try again.");
  const body = parseJournalBody(r.body);
  if (!body.ok) return fail(422, body.message);

  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await updateJournalEntry(token, r.id, body.value, r.version as number);
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}

/** Deletes an entry, guarded by If-Match like the edit path. */
export async function deleteEntry(input: unknown): Promise<ActionResult<{ id: string; deleted: true }>> {
  const r = (typeof input === "object" && input !== null ? input : {}) as Record<string, unknown>;
  if (!isUuid(r.id)) return fail(422, "Missing or invalid entry id.");
  if (!Number.isInteger(r.version) || (r.version as number) < 0) return fail(422, "Missing entry version — reload the page and try again.");

  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await deleteJournalEntry(token, r.id, r.version as number);
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}
