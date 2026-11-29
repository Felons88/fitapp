import { describe, expect, it, vi } from "vitest";
import {
  decodeSessionEmail,
  estimateE1rm,
  foodEntryPayload,
  getHydrationDay,
  getNutritionDay,
  getPlan,
  isoWeekStart,
  isWorkoutStatus,
  listPlans,
  listWorkouts,
  localDateYmd,
  normalizeHydrationDay,
  normalizeNutritionDay,
  parseFoodInput,
  planExerciseRows,
  sessionsThisWeek,
  waterEntryPayload,
  WATER_QUICK_ADD_ML,
  type Plan,
} from "./data";

const jsonResponse = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

describe("date helpers", () => {
  it("localDateYmd formats YYYY-MM-DD", () => {
    expect(localDateYmd(new Date("2026-11-28T15:00:00"))).toMatch(/^\d{4}-\d{2}-\d{2}$/);
  });

  it("isoWeekStart returns the Monday of the ISO week", () => {
    expect(isoWeekStart("2026-11-28")).toBe("2026-11-23"); // Saturday → same Monday
    expect(isoWeekStart("2026-11-23")).toBe("2026-11-23"); // already Monday
    expect(isoWeekStart("2026-11-22")).toBe("2026-11-16"); // Sunday → previous week
  });
});

describe("sessionsThisWeek", () => {
  it("counts only sessions in the current ISO week", () => {
    const today = new Date("2026-11-28T12:00:00"); // Saturday, week of 2026-11-23
    const workouts = [
      { started_at: "2026-11-25T09:00:00" }, // same week
      { started_at: "2026-11-23T09:00:00" }, // Monday, same week
      { started_at: "2026-11-22T09:00:00" }, // previous week
    ];
    expect(sessionsThisWeek(workouts, today)).toBe(2);
  });

  it("returns 0 for an empty log", () => expect(sessionsThisWeek([], new Date())).toBe(0));
});

describe("estimateE1rm (Epley)", () => {
  it("computes weight * (1 + reps/30)", () => {
    expect(estimateE1rm(100, 10)).toBeCloseTo(133.333, 2);
    expect(estimateE1rm(60, 0)).toBe(60);
  });
});

describe("isWorkoutStatus", () => {
  it("accepts the API enum and rejects anything else", () => {
    expect(isWorkoutStatus("completed")).toBe(true);
    expect(isWorkoutStatus("done")).toBe(false);
    expect(isWorkoutStatus(3)).toBe(false);
  });
});

describe("action payload mapping", () => {
  it("waterEntryPayload maps to the WaterEntry contract", () => {
    expect(waterEntryPayload("w-1", "2026-11-28", WATER_QUICK_ADD_ML)).toEqual({ id: "w-1", local_date: "2026-11-28", ml: 250 });
  });

  it("foodEntryPayload maps camelCase input to the FoodEntry contract", () => {
    expect(foodEntryPayload("f-1", "2026-11-28", { description: "Chicken bowl", kcal: 620, proteinG: 42 })).toEqual({
      id: "f-1",
      local_date: "2026-11-28",
      description: "Chicken bowl",
      kcal: 620,
      protein_g: 42,
      is_estimate: false,
    });
  });

  it("foodEntryPayload sends nulls for omitted macros", () => {
    const body = foodEntryPayload("f-2", "2026-11-28", { description: "Coffee", kcal: null, proteinG: null });
    expect(body.kcal).toBeNull();
    expect(body.protein_g).toBeNull();
  });
});

describe("parseFoodInput validation", () => {
  it("accepts a valid entry and trims the description", () => {
    expect(parseFoodInput({ description: "  Eggs  ", kcal: "140", proteinG: "12.5" })).toEqual({
      ok: true,
      value: { description: "Eggs", kcal: 140, proteinG: 12.5 },
    });
  });

  it("treats empty/omitted macro fields as null", () => {
    expect(parseFoodInput({ description: "Tea" })).toEqual({ ok: true, value: { description: "Tea", kcal: null, proteinG: null } });
  });

  it("rejects a missing or overlong description", () => {
    expect(parseFoodInput({ description: "   " }).ok).toBe(false);
    expect(parseFoodInput({ description: "x".repeat(161) }).ok).toBe(false);
    expect(parseFoodInput({}).ok).toBe(false);
  });

  it("rejects out-of-range or non-integer kcal", () => {
    expect(parseFoodInput({ description: "x", kcal: 5001 }).ok).toBe(false);
    expect(parseFoodInput({ description: "x", kcal: 12.5 }).ok).toBe(false);
    expect(parseFoodInput({ description: "x", kcal: -1 }).ok).toBe(false);
    expect(parseFoodInput({ description: "x", kcal: "lots" }).ok).toBe(false);
  });

  it("rejects out-of-range protein", () => {
    expect(parseFoodInput({ description: "x", proteinG: 501 }).ok).toBe(false);
  });
});

describe("nutrition/hydration day shaping", () => {
  it("normalizes numeric strings in entries, totals and target", () => {
    const day = normalizeNutritionDay({
      entries: [{ id: "e1", local_date: "2026-11-28", description: "Oats", kcal: "310", protein_g: "11.5", is_estimate: true }],
      totals: { kcal: "310", protein_g: "11.5" },
      target: { kcal: "2400", protein_g: "160" },
      estimate: true,
    });
    expect(day.entries[0]).toEqual({ id: "e1", local_date: "2026-11-28", description: "Oats", kcal: 310, protein_g: 11.5, is_estimate: true });
    expect(day.totals).toEqual({ kcal: 310, protein_g: 11.5 });
    expect(day.target).toEqual({ kcal: 2400, protein_g: 160 });
    expect(day.estimate).toBe(true);
  });

  it("handles a day with no entries and no target", () => {
    const day = normalizeNutritionDay({ entries: [], totals: { kcal: 0, protein_g: 0 }, target: null, estimate: true });
    expect(day.entries).toEqual([]);
    expect(day.target).toBeNull();
  });

  it("normalizes hydration entries", () => {
    const day = normalizeHydrationDay({ total_ml: "500", entries: [{ id: "w1", ml: "250", created_at: "2026-11-28T08:00:00Z" }] });
    expect(day.total_ml).toBe(500);
    expect(day.entries[0].ml).toBe(250);
  });
});

describe("fetchers", () => {
  it("listWorkouts unwraps the envelope", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, {
        data: [{ id: "w1", owner_id: "u1", title: "Push day", status: "completed", started_at: "2026-11-25T09:00:00Z", ended_at: null, version: 3 }],
        version: 0,
        request_id: "r1",
      }),
    );
    const out = await listWorkouts("jwt", { fetchImpl });
    expect(out.data[0].title).toBe("Push day");
    const [url] = fetchImpl.mock.calls[0] as unknown as [string];
    expect(url).toMatch(/\/v1\/workouts$/);
  });

  it("getNutritionDay sends the date param and normalizes the payload", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, { data: { entries: [], totals: { kcal: 0, protein_g: 0 }, target: null, estimate: true }, version: 0, request_id: "r" }),
    );
    const out = await getNutritionDay("jwt", "2026-11-28", { fetchImpl });
    expect(out.data.entries).toEqual([]);
    const [url] = fetchImpl.mock.calls[0] as unknown as [string];
    expect(url).toMatch(/\/v1\/nutrition\/day\?date=2026-11-28$/);
  });

  it("getHydrationDay normalizes totals", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: { total_ml: "750", entries: [] }, version: 0, request_id: "r" }));
    const out = await getHydrationDay("jwt", "2026-11-28", { fetchImpl });
    expect(out.data.total_ml).toBe(750);
  });
});

describe("decodeSessionEmail (display only)", () => {
  const fakeJwt = (claims: Record<string, unknown>) => `h.${Buffer.from(JSON.stringify(claims)).toString("base64url")}.s`;

  it("extracts the email claim", () => {
    expect(decodeSessionEmail(fakeJwt({ email: "sam@example.com", sub: "u1" }))).toBe("sam@example.com");
  });

  it("returns null when there is no email claim", () => {
    expect(decodeSessionEmail(fakeJwt({ sub: "u1" }))).toBeNull();
  });

  it("returns null for malformed or missing tokens", () => {
    expect(decodeSessionEmail("not-a-jwt")).toBeNull();
    expect(decodeSessionEmail("a.!!!.c")).toBeNull();
    expect(decodeSessionEmail(undefined)).toBeNull();
    expect(decodeSessionEmail("")).toBeNull();
  });
});

const samplePlan: Plan = {
  id: "p-1",
  name: "Push/pull",
  goal: "general",
  archived: false,
  version: 3,
  days: [
    {
      id: "d-2",
      position: 1,
      name: "Day 2 — pull",
      exercises: [
        { id: "e-3", exercise_id: "x-3", position: 0, target_sets: 3, rep_min: 8, rep_max: 12, rest_seconds: 90 },
        { id: "e-4", exercise_id: "x-4", position: 1, target_sets: 3, rep_min: 10, rep_max: 15, rest_seconds: 60 },
      ],
    },
    {
      id: "d-1",
      position: 0,
      name: "Day 1 — push",
      exercises: [{ id: "e-1", exercise_id: "x-1", position: 0, target_sets: 4, rep_min: 5, rep_max: 8, rest_seconds: 120 }],
    },
  ],
};

describe("planExerciseRows", () => {
  it("flattens days in position order with day names attached", () => {
    const rows = planExerciseRows(samplePlan);
    expect(rows.map((r) => r.entry.id)).toEqual(["e-1", "e-3", "e-4"]);
    expect(rows[0].dayName).toBe("Day 1 — push");
    expect(rows[1].dayName).toBe("Day 2 — pull");
  });

  it("returns an empty list for a plan with no days", () => {
    expect(planExerciseRows({ ...samplePlan, days: [] })).toEqual([]);
  });
});

describe("plan fetchers", () => {
  it("listPlans hits /v1/plans and unwraps the array", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: [samplePlan], version: 0, request_id: "pl1" }));
    const out = await listPlans("jwt", { fetchImpl });
    expect(out.data[0].days).toHaveLength(2);
    const [url] = fetchImpl.mock.calls[0] as unknown as [string];
    expect(url).toMatch(/\/v1\/plans$/);
  });

  it("getPlan encodes the id in the path", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: samplePlan, version: 3, request_id: "pl2" }));
    const out = await getPlan("jwt", "p-1", { fetchImpl });
    expect(out.data.version).toBe(3);
    const [url] = fetchImpl.mock.calls[0] as unknown as [string];
    expect(url).toMatch(/\/v1\/plans\/p-1$/);
  });
});
