import { describe, expect, it, vi } from "vitest";
import {
  ApiError,
  createJournalEntry,
  deleteCalendarSession,
  deleteJournalEntry,
  generateWeeklyReport,
  getCalendarMonth,
  getProgression,
  getVolumeAnalytics,
  getWeeklyReport,
  isCalendarMonth,
  isDateOnly,
  isJournalEntryKind,
  JOURNAL_MAX_LIMIT,
  JOURNAL_PAGE_SIZE,
  listExercises,
  listJournalEntries,
  listWeeklyReports,
  parseCalendarMonth,
  parseJournalBody,
  parseJournalEntryInput,
  parseScheduleInput,
  patchCalendarSession,
  scheduleCalendarSession,
  shiftCalendarMonth,
  updateJournalEntry,
  WEEKLY_REPORTS_MAX_LIMIT,
  WEEKLY_REPORTS_PAGE_SIZE,
} from "../../lib/api";

const jsonResponse = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

const call = (fetchImpl: ReturnType<typeof vi.fn>, n = 0) => fetchImpl.mock.calls[n] as unknown as [string, RequestInit];
const headers = (fetchImpl: ReturnType<typeof vi.fn>, n = 0) => call(fetchImpl, n)[1].headers as Record<string, string>;

const UID = "6f3c2d4a-1111-4222-8333-9a0b1c2d3e4f";
const KEY = "7a4b3c2d-2222-4333-8444-1b2c3d4e5f6a";

// ---- Pure validators ----

describe("isDateOnly", () => {
  it("accepts real calendar dates and rejects rollovers", () => {
    expect(isDateOnly("2026-02-28")).toBe(true);
    expect(isDateOnly("2024-02-29")).toBe(true); // leap year
    for (const bad of ["2026-02-31", "2026-13-01", "2026-00-10", "2026-2-3", "March 2", "", 20260302, null]) {
      expect(isDateOnly(bad)).toBe(false);
    }
  });
});

describe("isJournalEntryKind", () => {
  it("accepts exactly the contract kinds", () => {
    expect(isJournalEntryKind("written")).toBe(true);
    expect(isJournalEntryKind("dictated")).toBe(true);
    for (const bad of ["voice", "WRITTEN", "", 1, null, undefined]) expect(isJournalEntryKind(bad)).toBe(false);
  });
});

describe("parseJournalBody", () => {
  it("trims and enforces the 1–10,000 char contract", () => {
    expect(parseJournalBody("  hello  ")).toEqual({ ok: true, value: "hello" });
    expect(parseJournalBody("   ").ok).toBe(false);
    expect(parseJournalBody("x".repeat(10_001)).ok).toBe(false);
    expect(parseJournalBody(42).ok).toBe(false);
  });
});

describe("parseJournalEntryInput", () => {
  it("maps a valid payload and defaults entry_kind to written", () => {
    const res = parseJournalEntryInput({ local_date: "2026-11-28", body: " felt strong " });
    expect(res).toEqual({ ok: true, value: { local_date: "2026-11-28", body: "felt strong", entry_kind: "written" } });
  });

  it("rejects a bad date, empty body or unknown kind", () => {
    expect(parseJournalEntryInput({ local_date: "2026-02-31", body: "x" }).ok).toBe(false);
    expect(parseJournalEntryInput({ local_date: "2026-11-28", body: "" }).ok).toBe(false);
    expect(parseJournalEntryInput({ local_date: "2026-11-28", body: "x", entry_kind: "voice" }).ok).toBe(false);
    expect(parseJournalEntryInput("junk").ok).toBe(false);
  });
});

describe("calendar month helpers", () => {
  it("isCalendarMonth accepts YYYY-MM with months 01–12", () => {
    expect(isCalendarMonth("2026-01")).toBe(true);
    expect(isCalendarMonth("2026-12")).toBe(true);
    for (const bad of ["2026-00", "2026-13", "2026-1", "jan", "", null]) expect(isCalendarMonth(bad)).toBe(false);
  });

  it("parseCalendarMonth normalizes the search param and falls back to null", () => {
    expect(parseCalendarMonth("2026-03")).toBe("2026-03");
    expect(parseCalendarMonth(["2026-03", "2020-01"])).toBe("2026-03");
    for (const bad of ["2026-13", "March", "", undefined]) expect(parseCalendarMonth(bad as never)).toBeNull();
  });

  it("shiftCalendarMonth moves across year boundaries", () => {
    expect(shiftCalendarMonth("2026-03", -1)).toBe("2026-02");
    expect(shiftCalendarMonth("2026-03", 1)).toBe("2026-04");
    expect(shiftCalendarMonth("2026-01", -1)).toBe("2025-12");
    expect(shiftCalendarMonth("2026-12", 1)).toBe("2027-01");
    expect(shiftCalendarMonth("2026-06", -6)).toBe("2025-12");
  });
});

describe("parseScheduleInput", () => {
  it("maps title + date and enforces the contract", () => {
    expect(parseScheduleInput({ title: "  Upper body ", local_date: "2026-12-01" })).toEqual({
      ok: true,
      value: { title: "Upper body", local_date: "2026-12-01" },
    });
    expect(parseScheduleInput({ title: "", local_date: "2026-12-01" }).ok).toBe(false);
    expect(parseScheduleInput({ title: "x".repeat(121), local_date: "2026-12-01" }).ok).toBe(false);
    expect(parseScheduleInput({ title: "Legs", local_date: "tomorrow" }).ok).toBe(false);
  });
});

// ---- Reports ----

const reportRow = {
  id: UID,
  owner_id: UID,
  week_start: "2026-11-23",
  metrics: {
    week_start: "2026-11-23",
    workouts: 3,
    sets: 24,
    reps: 180,
    volume_kg: 12450.5,
    streak_weeks: 4,
    pr_count: 1,
    top_exercises: [{ exercise_id: UID, name: "Squat", sets: 8, reps: 40, volume_kg: 6000 }],
  },
  narrative: null,
  source: "deterministic",
  generated_at: "2026-11-29T00:00:00Z",
  version: 1,
};

describe("listWeeklyReports", () => {
  it("unwraps the report array newest-first", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: [reportRow], version: 0, request_id: "req-r1" }));
    const out = await listWeeklyReports("jwt", {}, { fetchImpl });
    expect(out.data).toHaveLength(1);
    expect(out.data[0]?.metrics.top_exercises[0]?.name).toBe("Squat");
    const [url] = call(fetchImpl);
    expect(url).toMatch(new RegExp(`/v1/reports/weekly\\?limit=${WEEKLY_REPORTS_PAGE_SIZE}&offset=0$`));
  });

  it("clamps limit to the API maximum and floors offset at 0", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: [], version: 0 }));
    await listWeeklyReports("jwt", { limit: 500, offset: -3 }, { fetchImpl });
    expect(call(fetchImpl)[0]).toMatch(new RegExp(`limit=${WEEKLY_REPORTS_MAX_LIMIT}&offset=0$`));
  });
});

describe("getWeeklyReport", () => {
  it("fetches the single report for the week param", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: reportRow, version: 1, request_id: "req-r2" }));
    const out = await getWeeklyReport("jwt", "2026-11-25", { fetchImpl });
    expect(out.data.week_start).toBe("2026-11-23");
    expect(call(fetchImpl)[0]).toMatch(/\/v1\/reports\/weekly\/2026-11-25$/);
  });

  it("surfaces the 404 the API returns when no report exists for that week", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(404, { code: "not_found", message: "Resource not found", request_id: "req-r3", field_errors: [] }),
    );
    const err = (await getWeeklyReport("jwt", "2020-01-06", { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect(err.status).toBe(404);
    expect(err.code).toBe("not_found");
  });
});

describe("generateWeeklyReport", () => {
  it("posts an empty body for the last completed week with an idempotency key", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: reportRow, version: 1, request_id: "req-r4" }));
    await generateWeeklyReport("jwt", undefined, KEY, { fetchImpl });
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(/\/v1\/reports\/weekly\/generate$/);
    expect(init.method).toBe("POST");
    expect(headers(fetchImpl)["idempotency-key"]).toBe(KEY);
    expect(JSON.parse(init.body as string)).toEqual({});
  });

  it("posts {week_start} when a specific week is given", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: reportRow, version: 1 }));
    await generateWeeklyReport("jwt", "2026-11-16", KEY, { fetchImpl });
    expect(JSON.parse(call(fetchImpl)[1].body as string)).toEqual({ week_start: "2026-11-16" });
  });
});

// ---- Journal ----

const entryRow = {
  id: UID,
  local_date: "2026-11-28",
  body: "Felt strong on squats.",
  entry_kind: "written",
  ai_summary: null,
  ai_summary_source: null,
  created_at: "2026-11-28T20:00:00Z",
  updated_at: "2026-11-28T20:00:00Z",
  version: 3,
};

describe("listJournalEntries", () => {
  it("unwraps the { entries } projection at the API defaults", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: { entries: [entryRow] }, version: 0, request_id: "req-j1" }));
    const out = await listJournalEntries("jwt", {}, { fetchImpl });
    expect(out.data.entries).toHaveLength(1);
    const [url] = call(fetchImpl);
    expect(url).toMatch(new RegExp(`/v1/journal\\?limit=${JOURNAL_PAGE_SIZE}&offset=0$`));
  });

  it("clamps limit at the API maximum of 200", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: { entries: [] }, version: 0 }));
    await listJournalEntries("jwt", { limit: 999 }, { fetchImpl });
    expect(call(fetchImpl)[0]).toMatch(new RegExp(`limit=${JOURNAL_MAX_LIMIT}`));
  });
});

describe("createJournalEntry", () => {
  it("posts the CreateEntry contract body with an idempotency key and unwraps the 201", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(201, { data: entryRow, version: 1, request_id: "req-j2" }));
    const out = await createJournalEntry(
      "jwt",
      { id: UID, local_date: "2026-11-28", body: "Felt strong on squats.", entry_kind: "dictated" },
      KEY,
      { fetchImpl },
    );
    expect(out.data.entry_kind).toBe("written");
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(/\/v1\/journal$/);
    expect(init.method).toBe("POST");
    expect(headers(fetchImpl)["idempotency-key"]).toBe(KEY);
    expect(JSON.parse(init.body as string)).toEqual({
      id: UID,
      local_date: "2026-11-28",
      body: "Felt strong on squats.",
      entry_kind: "dictated",
    });
  });
});

describe("updateJournalEntry", () => {
  it("sends PATCH {body} with the quoted If-Match version", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: entryRow, version: 4, request_id: "req-j3" }));
    const out = await updateJournalEntry("jwt", UID, "Updated text", 3, { fetchImpl });
    expect(out.data.version).toBe(3);
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(new RegExp(`/v1/journal/${UID}$`));
    expect(init.method).toBe("PATCH");
    expect(headers(fetchImpl)["if-match"]).toBe('"3"');
    expect(JSON.parse(init.body as string)).toEqual({ body: "Updated text" });
  });

  it("surfaces the 409 the API returns for a stale version", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(409, { code: "conflict", message: "Entry changed", request_id: "req-j4", field_errors: [], current: 5 }),
    );
    const err = (await updateJournalEntry("jwt", UID, "x", 3, { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect(err.status).toBe(409);
    expect(err.code).toBe("conflict");
    expect(err.message).toBe("Entry changed");
  });
});

describe("deleteJournalEntry", () => {
  it("sends DELETE with the quoted If-Match version and unwraps {deleted}", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: { id: UID, deleted: true }, version: 0 }));
    const out = await deleteJournalEntry("jwt", UID, 7, { fetchImpl });
    expect(out.data.deleted).toBe(true);
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(new RegExp(`/v1/journal/${UID}$`));
    expect(init.method).toBe("DELETE");
    expect(headers(fetchImpl)["if-match"]).toBe('"7"');
  });
});

// ---- Calendar ----

const scheduledRow = {
  id: UID,
  owner_id: UID,
  plan_id: null,
  workout_session_id: null,
  local_date: "2026-12-03",
  title: "Upper body",
  status: "planned",
  reminder_minutes_before: null,
  version: 2,
};

const workoutRow = {
  id: "1f2e3d4c-5555-4666-8777-0a1b2c3d4e5f",
  owner_id: UID,
  title: "Morning lift",
  status: "completed",
  started_at: "2026-12-01T08:00:00Z",
  ended_at: "2026-12-01T09:00:00Z",
  version: 1,
};

describe("getCalendarMonth", () => {
  it("fetches the month window and unwraps scheduled + workouts", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, { data: { month: "2026-12", scheduled: [scheduledRow], workouts: [workoutRow] }, version: 0, request_id: "req-c1" }),
    );
    const out = await getCalendarMonth("jwt", "2026-12", { fetchImpl });
    expect(out.data.month).toBe("2026-12");
    expect(out.data.scheduled[0]?.status).toBe("planned");
    expect(out.data.workouts[0]?.title).toBe("Morning lift");
    expect(call(fetchImpl)[0]).toMatch(/\/v1\/calendar\?month=2026-12$/);
  });
});

describe("scheduleCalendarSession", () => {
  it("posts {id, local_date, title} with an idempotency key", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(201, { data: scheduledRow, version: 1, request_id: "req-c2" }));
    const out = await scheduleCalendarSession("jwt", { id: UID, local_date: "2026-12-03", title: "Upper body" }, KEY, { fetchImpl });
    expect(out.data.status).toBe("planned");
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(/\/v1\/calendar\/schedule$/);
    expect(init.method).toBe("POST");
    expect(headers(fetchImpl)["idempotency-key"]).toBe(KEY);
    expect(JSON.parse(init.body as string)).toEqual({ id: UID, local_date: "2026-12-03", title: "Upper body" });
  });
});

describe("patchCalendarSession", () => {
  it("sends the transition patch with the quoted If-Match version", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: { ...scheduledRow, status: "skipped" }, version: 3 }));
    const out = await patchCalendarSession("jwt", UID, { status: "skipped" }, 2, { fetchImpl });
    expect(out.data.status).toBe("skipped");
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(new RegExp(`/v1/calendar/${UID}$`));
    expect(init.method).toBe("PATCH");
    expect(headers(fetchImpl)["if-match"]).toBe('"2"');
    expect(JSON.parse(init.body as string)).toEqual({ status: "skipped" });
  });

  it("sends local_date for a reschedule", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: { ...scheduledRow, status: "rescheduled", local_date: "2026-12-05" }, version: 3 }));
    await patchCalendarSession("jwt", UID, { status: "rescheduled", local_date: "2026-12-05" }, 2, { fetchImpl });
    expect(JSON.parse(call(fetchImpl)[1].body as string)).toEqual({ status: "rescheduled", local_date: "2026-12-05" });
  });

  it("parses an RFC 7807 problem+json 409 from an intermediary", async () => {
    const fetchImpl = vi.fn(async () =>
      new Response(JSON.stringify({ type: "about:blank", title: "Conflict", status: 409, detail: "Stale version" }), {
        status: 409,
        headers: { "content-type": "application/problem+json" },
      }),
    );
    const err = (await patchCalendarSession("jwt", UID, { status: "skipped" }, 2, { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err.status).toBe(409);
    expect(err.code).toBe("conflict");
    expect(err.message).toBe("Stale version");
  });
});

describe("deleteCalendarSession", () => {
  it("sends DELETE with the quoted If-Match version", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: { id: UID, deleted: true }, version: 0 }));
    const out = await deleteCalendarSession("jwt", UID, 2, { fetchImpl });
    expect(out.data).toEqual({ id: UID, deleted: true });
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(new RegExp(`/v1/calendar/${UID}$`));
    expect(init.method).toBe("DELETE");
    expect(headers(fetchImpl)["if-match"]).toBe('"2"');
  });
});

// ---- Analytics ----

describe("getProgression", () => {
  it("fetches the per-exercise e1RM series", async () => {
    const points = [{ date: "2026-11-26", e1rm: 102.4, bestWeightKg: 90, reps: 5 }];
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, { data: { exercise_id: UID, points, unit: "kg" }, version: 0, request_id: "req-a1" }),
    );
    const out = await getProgression("jwt", UID, { fetchImpl });
    expect(out.data.points[0]?.e1rm).toBe(102.4);
    expect(call(fetchImpl)[0]).toMatch(new RegExp(`/v1/analytics/progression\\?exercise_id=${UID}$`));
  });

  it("surfaces the 422 the API returns for a non-uuid exercise_id", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(422, {
        code: "validation_failed",
        message: "exercise_id (uuid) is required",
        request_id: "req-a2",
        field_errors: [{ field: "exercise_id", message: "must be a uuid" }],
      }),
    );
    const err = (await getProgression("jwt", "not-a-uuid", { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err.status).toBe(422);
    expect(err.code).toBe("validation_failed");
    expect(err.fieldErrors[0]?.field).toBe("exercise_id");
  });
});

describe("getVolumeAnalytics", () => {
  it("requests all-exercise volume without a query param", async () => {
    const weeks = [{ weekStart: "2026-11-23", exerciseId: UID, sets: 8, totalReps: 40, volumeKg: 6000 }];
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: { weeks, unit: "kg" }, version: 0 }));
    const out = await getVolumeAnalytics("jwt", undefined, { fetchImpl });
    expect(out.data.weeks[0]?.volumeKg).toBe(6000);
    expect(call(fetchImpl)[0]).toMatch(/\/v1\/analytics\/volume$/);
  });

  it("narrows to one exercise when exerciseId is given", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: { weeks: [], unit: "kg" }, version: 0 }));
    await getVolumeAnalytics("jwt", UID, { fetchImpl });
    expect(call(fetchImpl)[0]).toMatch(new RegExp(`/v1/analytics/volume\\?exercise_id=${UID}$`));
  });
});

// ---- Exercise catalog ----

describe("listExercises", () => {
  it("fetches the catalog at the max page limit for the selector", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, {
        data: [
          {
            id: UID,
            slug: "squat",
            name: "Squat",
            pattern: "squat",
            equipment: ["barbell"],
            difficulty: "intermediate",
            instructions: "…",
            camera_tracking_status: "validated",
            muscles: [{ muscle: "quads", role: "primary" }],
          },
        ],
        version: 0,
      }),
    );
    const out = await listExercises("jwt", { fetchImpl });
    expect(out.data[0]?.name).toBe("Squat");
    expect(call(fetchImpl)[0]).toMatch(/\/v1\/exercises\?limit=100$/);
  });
});
