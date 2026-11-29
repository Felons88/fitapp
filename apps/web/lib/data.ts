/**
 * Typed fetchers and pure data-shaping helpers for the authenticated app
 * dashboard. Mirrors the shapes returned by the RepSense API routes
 * (apps/api/src/routes-*.ts) and unwraps the `{ data, version }` envelope via
 * {@link apiFetch} from `./api`.
 *
 * This module is intentionally free of Next.js imports so it can be unit-tested
 * with a stubbed `fetch` — every fetcher accepts `fetchImpl` through `opts`.
 */

import { apiFetch, type ApiFetchOptions, type Envelope } from "./api";

// ---- Workouts (routes-extra.ts) ----

export const WORKOUT_STATUSES = ["active", "paused", "completed", "abandoned"] as const;
export type WorkoutStatus = (typeof WORKOUT_STATUSES)[number];

export function isWorkoutStatus(value: unknown): value is WorkoutStatus {
  return typeof value === "string" && (WORKOUT_STATUSES as readonly string[]).includes(value);
}

export type WorkoutSummary = {
  id: string;
  owner_id: string;
  title: string;
  status: WorkoutStatus;
  started_at: string;
  ended_at: string | null;
  version: number;
};

export type WorkoutSet = {
  id: string;
  workout_id: string;
  exercise_id: string;
  set_index: number;
  reps: number;
  weight: number | null;
  unit: "kg" | "lb";
  rpe: number | null;
  source: "manual" | "voice" | "camera";
  version: number;
};

export type WorkoutDetail = WorkoutSummary & { sets: WorkoutSet[] };

// ---- Streak / consistency (routes-insights.ts → domain consistency()) ----

export type StreakWeek = {
  weekStart: string;
  completedDays: number;
  target: number;
  met: boolean;
  excused: boolean;
};

export type Streak = { weeks: StreakWeek[]; streakWeeks: number };

// ---- Progress (routes-plans.ts GET /v1/progress) ----

export type WeeklyVolume = { week_start: string; sets: number; volume_kg: number };

export type PersonalRecord = {
  exercise_id: string;
  best_weight_kg: number;
  best_e1rm_kg: number | null;
  best_set_volume_kg: number;
  achieved_at: string;
};

export type Progress = { weekly_volume: WeeklyVolume[]; records: PersonalRecord[] };

// ---- Nutrition & hydration (routes-health.ts) ----

export type NutritionEntry = {
  id: string;
  local_date: string;
  description: string;
  kcal: number | null;
  protein_g: number | null;
  is_estimate: boolean;
};

export type NutritionDay = {
  entries: NutritionEntry[];
  totals: { kcal: number; protein_g: number };
  target: { kcal: number; protein_g: number } | null;
  estimate: boolean;
};

export type HydrationEntry = { id: string; ml: number; created_at: string };
export type HydrationDay = { total_ml: number; entries: HydrationEntry[] };

/** Reference water intake used for the progress bar only — the API has no water target. */
export const WATER_GUIDE_ML = 2000;

/** Fixed pour for the "Add water" quick action (one glass). */
export const WATER_QUICK_ADD_ML = 250;

// ---- Achievements (routes-extra.ts GET /v1/achievements) ----

export type EarnedAchievement = { code: string; earned_at: string };
export type AvailableAchievement = { code: string; name: string; description: string; category: string };
export type Achievements = { earned: EarnedAchievement[]; available: AvailableAchievement[] };

// ---- Training plans (routes-plans.ts loadPlan projection) ----

/** Mirrors the plan_exercises row inside `PlanDay` (loadPlan in routes-plans.ts). */
export type PlanExercise = {
  id: string;
  exercise_id: string;
  position: number;
  target_sets: number;
  rep_min: number;
  rep_max: number;
  rest_seconds: number;
};

/** One day of a plan; `exercises` are position-ordered. */
export type PlanDay = { id: string; position: number; name: string; exercises: PlanExercise[] };

/** Envelope `data` of GET /v1/plans and GET /v1/plans/:id — unarchived plans, newest first. */
export type Plan = { id: string; name: string; goal: string | null; archived: boolean; version: number; days: PlanDay[] };

/** One flattened exercise row of a plan — day context plus the entry the swap API needs. */
export type PlanExerciseRow = { dayName: string; dayPosition: number; entry: PlanExercise };

/**
 * Flattens a plan tree into display rows: every exercise annotated with its
 * day name, ordered by day position then exercise position.
 */
export function planExerciseRows(plan: Plan): PlanExerciseRow[] {
  const rows: PlanExerciseRow[] = [];
  for (const day of [...plan.days].sort((a, b) => a.position - b.position)) {
    for (const entry of [...day.exercises].sort((a, b) => a.position - b.position)) {
      rows.push({ dayName: day.name, dayPosition: day.position, entry });
    }
  }
  return rows;
}

// ---- Pure shaping helpers (unit-tested) ----

/** YYYY-MM-DD for a Date in the server's local timezone (mirrors en-CA formatting). */
export function localDateYmd(d: Date = new Date()): string {
  const parts = new Intl.DateTimeFormat("en-CA", { year: "numeric", month: "2-digit", day: "2-digit" }).formatToParts(d);
  const g = (t: string) => parts.find((p) => p.type === t)?.value ?? "";
  return `${g("year")}-${g("month")}-${g("day")}`;
}

/** Monday of the ISO week containing the given YYYY-MM-DD (pure calendar math). */
export function isoWeekStart(ymd: string): string {
  const [y, m, d] = ymd.split("-").map(Number) as [number, number, number];
  const dt = new Date(Date.UTC(y, m - 1, d));
  const dow = (dt.getUTCDay() + 6) % 7;
  dt.setUTCDate(dt.getUTCDate() - dow);
  return dt.toISOString().slice(0, 10);
}

/** Count of sessions started in the same ISO week as `today`. */
export function sessionsThisWeek(workouts: Pick<WorkoutSummary, "started_at">[], today: Date = new Date()): number {
  const ws = isoWeekStart(localDateYmd(today));
  return workouts.filter((w) => isoWeekStart(localDateYmd(new Date(w.started_at))) === ws).length;
}

/** Epley estimate of one-rep max. Always displayed with an "est." label in the UI. */
export function estimateE1rm(weight: number, reps: number): number {
  return weight * (1 + reps / 30);
}

/** Normalizes a raw food_entries row (pg may serialize numerics as strings). */
export function normalizeNutritionEntry(raw: Record<string, unknown>): NutritionEntry {
  const num = (v: unknown): number | null => (v === null || v === undefined ? null : Number(v));
  return {
    id: String(raw.id ?? ""),
    local_date: String(raw.local_date ?? ""),
    description: String(raw.description ?? ""),
    kcal: num(raw.kcal),
    protein_g: num(raw.protein_g),
    is_estimate: raw.is_estimate === true,
  };
}

/** Normalizes GET /v1/nutrition/day into the typed NutritionDay shape. */
export function normalizeNutritionDay(raw: unknown): NutritionDay {
  const r = (raw ?? {}) as Record<string, unknown>;
  const entries = Array.isArray(r.entries) ? (r.entries as Record<string, unknown>[]).map(normalizeNutritionEntry) : [];
  const totals = (r.totals ?? {}) as Record<string, unknown>;
  const target = (r.target ?? null) as Record<string, unknown> | null;
  return {
    entries,
    totals: { kcal: Number(totals.kcal ?? 0), protein_g: Number(totals.protein_g ?? 0) },
    target: target ? { kcal: Number(target.kcal ?? 0), protein_g: Number(target.protein_g ?? 0) } : null,
    estimate: r.estimate === true,
  };
}

/** Normalizes GET /v1/hydration/day. */
export function normalizeHydrationDay(raw: unknown): HydrationDay {
  const r = (raw ?? {}) as Record<string, unknown>;
  const entries = Array.isArray(r.entries)
    ? (r.entries as Record<string, unknown>[]).map((e) => ({ id: String(e.id ?? ""), ml: Number(e.ml ?? 0), created_at: String(e.created_at ?? "") }))
    : [];
  return { total_ml: Number(r.total_ml ?? 0), entries };
}

/** Body for POST /v1/hydration/entries (WaterEntry contract). */
export function waterEntryPayload(id: string, localDate: string, ml: number): { id: string; local_date: string; ml: number } {
  return { id, local_date: localDate, ml };
}

export type FoodInput = { description: string; kcal: number | null; proteinG: number | null };

/**
 * Validates client-controlled food form input against the FoodEntry contract
 * (description 1–160 chars, kcal int 0–5000, protein 0–500 g).
 */
export function parseFoodInput(raw: unknown): { ok: true; value: FoodInput } | { ok: false; message: string } {
  const r = (typeof raw === "object" && raw !== null ? raw : {}) as Record<string, unknown>;
  const description = typeof r.description === "string" ? r.description.trim() : "";
  if (description.length < 1 || description.length > 160) {
    return { ok: false, message: "Describe the food in 1–160 characters." };
  }
  const num = (v: unknown, max: number, name: string, integer: boolean): { ok: true; value: number | null } | { ok: false; message: string } => {
    if (v === undefined || v === null || v === "") return { ok: true, value: null };
    const n = Number(v);
    if (!Number.isFinite(n) || n < 0 || n > max || (integer && !Number.isInteger(n))) {
      return { ok: false, message: `${name} must be a ${integer ? "whole " : ""}number between 0 and ${max}.` };
    }
    return { ok: true, value: n };
  };
  const kcal = num(r.kcal, 5000, "Calories", true);
  if (!kcal.ok) return kcal;
  const proteinG = num(r.proteinG ?? r.protein_g, 500, "Protein", false);
  if (!proteinG.ok) return proteinG;
  return { ok: true, value: { description, kcal: kcal.value, proteinG: proteinG.value } };
}

/** Body for POST /v1/nutrition/entries (FoodEntry contract). */
export function foodEntryPayload(
  id: string,
  localDate: string,
  input: FoodInput,
): { id: string; local_date: string; description: string; kcal: number | null; protein_g: number | null; is_estimate: boolean } {
  return { id, local_date: localDate, description: input.description, kcal: input.kcal, protein_g: input.proteinG, is_estimate: false };
}

/**
 * Display-only decode of the session JWT payload (Supabase access tokens carry
 * an `email` claim). NOT a verification — the API still validates the token;
 * this only fills in the account menu label.
 */
export function decodeSessionEmail(token: string | undefined | null): string | null {
  if (!token) return null;
  const payload = token.split(".")[1];
  if (!payload) return null;
  try {
    const claims = JSON.parse(Buffer.from(payload, "base64url").toString("utf8")) as Record<string, unknown>;
    return typeof claims.email === "string" && claims.email ? claims.email : null;
  } catch {
    return null;
  }
}

// ---- Fetchers ----

type Opts = Partial<ApiFetchOptions>;

export function listWorkouts(token: string, opts: Opts = {}) {
  return apiFetch<WorkoutSummary[]>("/v1/workouts", { ...opts, token });
}

export function getWorkout(token: string, id: string, opts: Opts = {}) {
  return apiFetch<WorkoutDetail>(`/v1/workouts/${encodeURIComponent(id)}`, { ...opts, token });
}

/** GET /v1/streak — weeks come back newest-first (index 0 is the current week). */
export function getStreak(token: string, opts: Opts = {}) {
  return apiFetch<Streak>("/v1/streak", { ...opts, token });
}

export function getProgress(token: string, weeks = 12, opts: Opts = {}) {
  return apiFetch<Progress>(`/v1/progress?weeks=${weeks}`, { ...opts, token });
}

export function getNutritionDay(token: string, date: string, opts: Opts = {}): Promise<Envelope<NutritionDay>> {
  return apiFetch<unknown>(`/v1/nutrition/day?date=${encodeURIComponent(date)}`, { ...opts, token }).then((env) => ({
    ...env,
    data: normalizeNutritionDay(env.data),
  }));
}

export function getHydrationDay(token: string, date: string, opts: Opts = {}): Promise<Envelope<HydrationDay>> {
  return apiFetch<unknown>(`/v1/hydration/day?date=${encodeURIComponent(date)}`, { ...opts, token }).then((env) => ({
    ...env,
    data: normalizeHydrationDay(env.data),
  }));
}

export function listAchievements(token: string, opts: Opts = {}) {
  return apiFetch<Achievements>("/v1/achievements", { ...opts, token });
}

/** GET /v1/plans — the caller's unarchived plans (full day/exercise tree), newest first. */
export function listPlans(token: string, opts: Opts = {}) {
  return apiFetch<Plan[]>("/v1/plans", { ...opts, token });
}

/** GET /v1/plans/:id — one plan tree. 404 for unknown ids (RLS hides other owners' plans). */
export function getPlan(token: string, id: string, opts: Opts = {}) {
  return apiFetch<Plan>(`/v1/plans/${encodeURIComponent(id)}`, { ...opts, token });
}

export function addWaterEntry(token: string, payload: ReturnType<typeof waterEntryPayload>, idempotencyKey: string, opts: Opts = {}) {
  return apiFetch<{ id: string }>("/v1/hydration/entries", { ...opts, token, method: "POST", body: payload, idempotencyKey });
}

export function addFoodEntry(token: string, payload: ReturnType<typeof foodEntryPayload>, idempotencyKey: string, opts: Opts = {}) {
  return apiFetch<Record<string, unknown>>("/v1/nutrition/entries", { ...opts, token, method: "POST", body: payload, idempotencyKey }).then(
    (env) => ({ ...env, data: normalizeNutritionEntry(env.data) }),
  );
}
