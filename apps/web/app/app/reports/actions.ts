"use server";

import { randomUUID } from "node:crypto";
import { cookies } from "next/headers";
import { refresh } from "next/cache";
import { ApiError, generateWeeklyReport, type WeeklyReport } from "@/lib/api";

export type ActionError = { status: number; code: string; message: string };
export type ActionResult<T> = { ok: true; value: T } | { ok: false; error: ActionError };

const SESSION_COOKIE = "session";

const SIGNED_OUT: ActionError = {
  status: 401,
  code: "unauthenticated",
  message: "You need to be signed in to generate a report.",
};

function toActionError(e: unknown): ActionError {
  if (e instanceof ApiError) return { status: e.status, code: e.code, message: e.message };
  return { status: 0, code: "unavailable", message: "The report service could not be reached. Try again in a moment." };
}

/**
 * Generates the deterministic report for the last completed ISO week.
 * Idempotent per generated key; the API recomputes metrics from the caller's
 * real logged sets — no narrative is fabricated.
 */
export async function generateReport(): Promise<ActionResult<WeeklyReport>> {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await generateWeeklyReport(token, undefined, randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}
