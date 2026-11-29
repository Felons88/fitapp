"use server";

import { randomUUID } from "node:crypto";
import { cookies } from "next/headers";
import { refresh } from "next/cache";
import { ApiError } from "@/lib/api";
import {
  addFoodEntry,
  addWaterEntry,
  foodEntryPayload,
  localDateYmd,
  parseFoodInput,
  waterEntryPayload,
  WATER_QUICK_ADD_ML,
  type NutritionEntry,
} from "@/lib/data";

export type ActionError = { status: number; code: string; message: string };
export type ActionResult<T> = { ok: true; value: T } | { ok: false; error: ActionError };

const SESSION_COOKIE = "session";

const SIGNED_OUT: ActionError = {
  status: 401,
  code: "unauthenticated",
  message: "You need to be signed in to log nutrition.",
};

function toActionError(e: unknown): ActionError {
  if (e instanceof ApiError) return { status: e.status, code: e.code, message: e.message };
  return { status: 0, code: "unavailable", message: "The nutrition service could not be reached. Try again in a moment." };
}

/** Logs one glass of water (250 ml) for today. Idempotent per generated key. */
export async function addWater(): Promise<ActionResult<{ id: string }>> {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await addWaterEntry(token, waterEntryPayload(randomUUID(), localDateYmd(), WATER_QUICK_ADD_ML), randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}

/** Logs a food entry for today. Input is client-controlled — validated before use. */
export async function addFood(input: unknown): Promise<ActionResult<NutritionEntry>> {
  const parsed = parseFoodInput(input);
  if (!parsed.ok) {
    return { ok: false, error: { status: 422, code: "validation_failed", message: parsed.message } };
  }
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return { ok: false, error: SIGNED_OUT };
  try {
    const res = await addFoodEntry(token, foodEntryPayload(randomUUID(), localDateYmd(), parsed.value), randomUUID());
    refresh();
    return { ok: true, value: res.data };
  } catch (e) {
    return { ok: false, error: toActionError(e) };
  }
}
