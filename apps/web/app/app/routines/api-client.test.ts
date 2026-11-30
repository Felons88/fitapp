import { describe, expect, it, vi } from "vitest";
import {
  ApiError,
  copyRoutine,
  createRoutine,
  deleteRoutine,
  getRoutine,
  listRoutines,
  parseRoutineExercise,
  parseRoutineExerciseList,
  parseRoutineInput,
  parseRoutineName,
  ROUTINE_MAX_EXERCISES,
  ROUTINE_NAME_MAX,
  updateRoutine,
} from "../../../lib/api";

const jsonResponse = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

const call = (fetchImpl: ReturnType<typeof vi.fn>, n = 0) => fetchImpl.mock.calls[n] as unknown as [string, RequestInit];
const headers = (fetchImpl: ReturnType<typeof vi.fn>, n = 0) => call(fetchImpl, n)[1].headers as Record<string, string>;

const UID = "6f3c2d4a-1111-4222-8333-9a0b1c2d3e4f";
const UID2 = "8e5d4c3b-2222-4333-8444-2c3d4e5f6a7b";
const KEY = "7a4b3c2d-2222-4333-8444-1b2c3d4e5f6a";

const routineExerciseRow = {
  id: UID2,
  exercise_id: UID,
  position: 0,
  target_sets: 3,
  rep_min: 8,
  rep_max: 12,
  rest_seconds: 90,
};

const routineRow = {
  id: UID,
  name: "Push day",
  archived: false,
  version: 2,
  exercises: [routineExerciseRow],
};

// ---- Pure validators ----

describe("parseRoutineName", () => {
  it("trims and enforces the 1–80 char contract", () => {
    expect(parseRoutineName("  Push day  ")).toEqual({ ok: true, value: "Push day" });
    expect(parseRoutineName("   ").ok).toBe(false);
    expect(parseRoutineName("x".repeat(ROUTINE_NAME_MAX + 1)).ok).toBe(false);
    expect(parseRoutineName(42).ok).toBe(false);
  });
});

describe("parseRoutineExercise", () => {
  const good = { exercise_id: UID, target_sets: 3, rep_min: 8, rep_max: 12, rest_seconds: 90 };

  it("maps a valid row and keeps an optional row id", () => {
    expect(parseRoutineExercise(good)).toEqual({ ok: true, value: good });
    expect(parseRoutineExercise({ ...good, id: UID2 })).toEqual({ ok: true, value: { ...good, id: UID2 } });
  });

  it("defaults rest_seconds to the API's 90s default when blank or omitted", () => {
    expect(parseRoutineExercise({ ...good, rest_seconds: "" })).toEqual({ ok: true, value: { ...good, rest_seconds: 90 } });
    const noRest = { exercise_id: good.exercise_id, target_sets: good.target_sets, rep_min: good.rep_min, rep_max: good.rep_max };
    expect(parseRoutineExercise(noRest)).toEqual({ ok: true, value: { ...noRest, rest_seconds: 90 } });
  });

  it("enforces rep_max >= rep_min like the contract refine", () => {
    const res = parseRoutineExercise({ ...good, rep_min: 12, rep_max: 8 });
    expect(res.ok).toBe(false);
    if (!res.ok) expect(res.message).toMatch(/greater than or equal/i);
  });

  it("rejects out-of-range numbers, non-integers and bad uuids", () => {
    for (const bad of [
      { ...good, target_sets: 0 },
      { ...good, target_sets: 21 },
      { ...good, rep_min: 0 },
      { ...good, rep_max: 101 },
      { ...good, rest_seconds: -1 },
      { ...good, rest_seconds: 901 },
      { ...good, target_sets: 2.5 },
      { ...good, exercise_id: "not-a-uuid" },
      { ...good, id: "not-a-uuid" },
    ]) {
      expect(parseRoutineExercise(bad).ok).toBe(false);
    }
  });

  it("coerces numeric strings from form inputs", () => {
    expect(parseRoutineExercise({ exercise_id: UID, target_sets: "3", rep_min: "8", rep_max: "12", rest_seconds: "60" })).toEqual({
      ok: true,
      value: { exercise_id: UID, target_sets: 3, rep_min: 8, rep_max: 12, rest_seconds: 60 },
    });
  });
});

describe("parseRoutineExerciseList", () => {
  it("rejects non-arrays and lists over the 30-exercise cap", () => {
    expect(parseRoutineExerciseList("junk").ok).toBe(false);
    const many = Array.from({ length: ROUTINE_MAX_EXERCISES + 1 }, () => ({
      exercise_id: UID,
      target_sets: 3,
      rep_min: 8,
      rep_max: 12,
      rest_seconds: 90,
    }));
    expect(parseRoutineExerciseList(many).ok).toBe(false);
  });

  it("prefixes row errors with the 1-based exercise position", () => {
    const res = parseRoutineExerciseList([{ exercise_id: UID, target_sets: 3, rep_min: 8, rep_max: 12 }, { exercise_id: "bad" }]);
    expect(res.ok).toBe(false);
    if (!res.ok) expect(res.message).toMatch(/^Exercise 2: /);
  });
});

describe("parseRoutineInput", () => {
  it("maps a valid create payload and defaults exercises to []", () => {
    expect(parseRoutineInput({ name: "Push day" })).toEqual({ ok: true, value: { name: "Push day", exercises: [] } });
    const full = parseRoutineInput({ name: " Legs ", exercises: [routineExerciseRow] });
    expect(full.ok).toBe(true);
    if (full.ok) {
      expect(full.value.name).toBe("Legs");
      expect(full.value.exercises[0]?.id).toBe(UID2);
    }
  });
});

// ---- Fetchers ----

describe("listRoutines", () => {
  it("unwraps the routine array", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: [routineRow], version: 0, request_id: "req-rl" }));
    const out = await listRoutines("jwt", { fetchImpl });
    expect(out.data).toHaveLength(1);
    expect(out.data[0]?.exercises[0]?.target_sets).toBe(3);
    expect(call(fetchImpl)[0]).toMatch(/\/v1\/routines$/);
  });
});

describe("getRoutine", () => {
  it("fetches one routine by id", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: routineRow, version: 2, request_id: "req-rg" }));
    const out = await getRoutine("jwt", UID, { fetchImpl });
    expect(out.data.name).toBe("Push day");
    expect(call(fetchImpl)[0]).toMatch(new RegExp(`/v1/routines/${UID}$`));
  });

  it("surfaces the 404 the API returns for an unknown routine", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(404, { code: "not_found", message: "Resource not found", request_id: "req-rn", field_errors: [] }),
    );
    const err = (await getRoutine("jwt", UID, { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err.status).toBe(404);
    expect(err.code).toBe("not_found");
  });
});

describe("createRoutine", () => {
  it("posts the CreateRoutine contract body with an idempotency key and unwraps the 201", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(201, { data: routineRow, version: 1, request_id: "req-rc" }));
    const out = await createRoutine(
      "jwt",
      {
        id: UID,
        name: "Push day",
        exercises: [{ id: UID2, exercise_id: UID, target_sets: 3, rep_min: 8, rep_max: 12, rest_seconds: 90 }],
      },
      KEY,
      { fetchImpl },
    );
    expect(out.data.version).toBe(2);
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(/\/v1\/routines$/);
    expect(init.method).toBe("POST");
    expect(headers(fetchImpl)["idempotency-key"]).toBe(KEY);
    expect(JSON.parse(init.body as string)).toEqual({
      id: UID,
      name: "Push day",
      exercises: [{ id: UID2, exercise_id: UID, target_sets: 3, rep_min: 8, rep_max: 12, rest_seconds: 90 }],
    });
  });
});

describe("updateRoutine", () => {
  it("sends the patch body with the quoted If-Match version and an idempotency key", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: { ...routineRow, archived: true }, version: 3, request_id: "req-ru" }));
    const out = await updateRoutine("jwt", UID, { archived: true }, 2, KEY, { fetchImpl });
    expect(out.data.archived).toBe(true);
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(new RegExp(`/v1/routines/${UID}$`));
    expect(init.method).toBe("PATCH");
    expect(headers(fetchImpl)["if-match"]).toBe('"2"');
    expect(headers(fetchImpl)["idempotency-key"]).toBe(KEY);
    expect(JSON.parse(init.body as string)).toEqual({ archived: true });
  });

  it("sends the ordered exercises replacement list", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: routineRow, version: 3 }));
    const exercises = [{ id: UID2, exercise_id: UID, target_sets: 4, rep_min: 6, rep_max: 10, rest_seconds: 120 }];
    await updateRoutine("jwt", UID, { name: "Push day+", exercises }, 2, KEY, { fetchImpl });
    expect(JSON.parse(call(fetchImpl)[1].body as string)).toEqual({ name: "Push day+", exercises });
  });

  it("surfaces the 409 the API returns for a stale version", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(409, { code: "conflict", message: "Stale version", request_id: "req-rc9", field_errors: [], current: routineRow }),
    );
    const err = (await updateRoutine("jwt", UID, { name: "x" }, 1, KEY, { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect(err.status).toBe(409);
    expect(err.code).toBe("conflict");
    expect(err.message).toBe("Stale version");
  });
});

describe("deleteRoutine", () => {
  it("sends DELETE with the quoted If-Match version and an idempotency key", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: { id: UID, deleted: true }, version: 0 }));
    const out = await deleteRoutine("jwt", UID, 2, KEY, { fetchImpl });
    expect(out.data.deleted).toBe(true);
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(new RegExp(`/v1/routines/${UID}$`));
    expect(init.method).toBe("DELETE");
    expect(headers(fetchImpl)["if-match"]).toBe('"2"');
    expect(headers(fetchImpl)["idempotency-key"]).toBe(KEY);
  });
});

describe("copyRoutine", () => {
  it("posts {id} to /v1/routines/:id/copy with an idempotency key", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(201, { data: { ...routineRow, id: UID2, name: "Push day (copy)" }, version: 1, request_id: "req-rcc" }),
    );
    const out = await copyRoutine("jwt", UID, { id: UID2 }, KEY, { fetchImpl });
    expect(out.data.name).toBe("Push day (copy)");
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(new RegExp(`/v1/routines/${UID}/copy$`));
    expect(init.method).toBe("POST");
    expect(headers(fetchImpl)["idempotency-key"]).toBe(KEY);
    expect(JSON.parse(init.body as string)).toEqual({ id: UID2 });
  });

  it("includes an optional custom name", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(201, { data: routineRow, version: 1 }));
    await copyRoutine("jwt", UID, { id: UID2, name: "Push day B" }, KEY, { fetchImpl });
    expect(JSON.parse(call(fetchImpl)[1].body as string)).toEqual({ id: UID2, name: "Push day B" });
  });
});
