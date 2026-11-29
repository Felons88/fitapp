import { describe, expect, it, vi } from "vitest";
import {
  ApiError,
  apiFetch,
  compareAssessments,
  consentPayload,
  createAssessment,
  DELETION_CONFIRMATION,
  deleteAssessment,
  deletionConfirmed,
  enrollProgram,
  getRecoveryCheckin,
  getRecoveryMap,
  isSubstituteReason,
  listAssessmentProtocols,
  listAssessments,
  listExerciseSubstitutes,
  listProgramTemplates,
  NOTIFICATION_CATEGORIES,
  parseAssessmentInput,
  parseCheckinInput,
  parseNotificationPreferencesPut,
  parseSuggestInput,
  PRIVACY_POLICY_VERSION,
  putNotificationPreferences,
  registerNotificationDevice,
  requestDeletion,
  submitRecoveryCheckin,
  substitutePlanExercise,
  suggestProgression,
  transitionProgramEnrollment,
  type AssessmentProtocol,
} from "./api";

const jsonResponse = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

describe("problem+json parsing", () => {
  it("parses the API Problem schema and preserves field errors", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(422, {
        code: "validation_failed",
        message: "Invalid request",
        request_id: "req-1",
        field_errors: [{ field: "purpose", message: "Invalid enum value" }],
      }),
    );
    const err = await apiFetch("/v1/privacy/consents", { token: "t", fetchImpl }).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(ApiError);
    const apiErr = err as ApiError;
    expect(apiErr.status).toBe(422);
    expect(apiErr.code).toBe("validation_failed");
    expect(apiErr.message).toBe("Invalid request");
    expect(apiErr.requestId).toBe("req-1");
    expect(apiErr.fieldErrors).toEqual([{ field: "purpose", message: "Invalid enum value" }]);
  });

  it("parses RFC 7807 problem+json (title/detail/status)", async () => {
    const fetchImpl = vi.fn(async () =>
      new Response(JSON.stringify({ type: "about:blank", title: "Unauthorized", status: 401, detail: "Token expired" }), {
        status: 401,
        headers: { "content-type": "application/problem+json" },
      }),
    );
    const err = (await apiFetch("/x", { token: "t", fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect(err.status).toBe(401);
    expect(err.code).toBe("unauthenticated");
    expect(err.message).toBe("Token expired");
    expect(err.reauthRequired).toBe(true);
  });

  it("falls back to status text for non-JSON bodies", async () => {
    const fetchImpl = vi.fn(async () => new Response("upstream broke", { status: 503, statusText: "Service Unavailable" }));
    const err = (await apiFetch("/x", { token: "t", fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect(err.status).toBe(503);
    expect(err.code).toBe("unavailable");
    expect(err.reauthRequired).toBe(false);
  });
});

describe("apiFetch envelope", () => {
  it("unwraps { data, version, request_id } and sends the bearer token", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: [{ purpose: "analytics", granted: true }], version: 0, request_id: "req-9" }));
    const out = await apiFetch<{ purpose: string; granted: boolean }[]>("/v1/privacy/consents", { token: "jwt-1", fetchImpl });
    expect(out.data).toEqual([{ purpose: "analytics", granted: true }]);
    expect(out.version).toBe(0);
    expect(out.requestId).toBe("req-9");
    const [, init] = fetchImpl.mock.calls[0] as unknown as [string, RequestInit];
    expect((init.headers as Record<string, string>).authorization).toBe("Bearer jwt-1");
  });
});

describe("consentPayload", () => {
  it("maps a toggle to the RecordConsent contract body", () => {
    expect(consentPayload("voice_cloud", true)).toEqual({ purpose: "voice_cloud", granted: true, policy_version: PRIVACY_POLICY_VERSION });
    expect(consentPayload("analytics", false).granted).toBe(false);
  });
});

describe("deletionConfirmed gate", () => {
  it("accepts only the exact confirmation text", () => {
    expect(deletionConfirmed(DELETION_CONFIRMATION)).toBe(true);
    expect(deletionConfirmed("  DELETE  ")).toBe(true);
    expect(deletionConfirmed("delete")).toBe(false);
    expect(deletionConfirmed("DELETE ACCOUNT")).toBe(false);
    expect(deletionConfirmed("")).toBe(false);
  });
});

describe("requestDeletion", () => {
  it("posts the confirm literal with an idempotency key", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(202, {
        data: { id: "d-1", status: "tombstoned", requested_at: "2026-11-28T00:00:00Z", completed_at: null },
        version: 1,
        request_id: "req-7",
      }),
    );
    const out = await requestDeletion("jwt-1", "6f3c2d4a-1111-4222-8333-9a0b1c2d3e4f", { fetchImpl });
    expect(out.data.status).toBe("tombstoned");
    const [url, init] = fetchImpl.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toMatch(/\/v1\/privacy\/deletions$/);
    expect(init.method).toBe("POST");
    const headers = init.headers as Record<string, string>;
    expect(headers["idempotency-key"]).toBe("6f3c2d4a-1111-4222-8333-9a0b1c2d3e4f");
    expect(JSON.parse(init.body as string)).toEqual({ confirm: "DELETE" });
  });

  it("surfaces the re-auth 401 the API returns for stale sessions", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(401, { code: "unauthenticated", message: "Recent sign-in required for account deletion", request_id: "req-8", field_errors: [] }),
    );
    const err = (await requestDeletion("jwt-1", "6f3c2d4a-1111-4222-8333-9a0b1c2d3e4f", { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect(err.reauthRequired).toBe(true);
    expect(err.message).toContain("Recent sign-in");
  });
});

const ALL_ON = Object.fromEntries(NOTIFICATION_CATEGORIES.map((c) => [c, true]));

describe("parseNotificationPreferencesPut", () => {
  it("maps a full client payload to the NotificationPreferencesPut contract", () => {
    const res = parseNotificationPreferencesPut({
      categories: { ...ALL_ON, prs: false },
      quiet_hours: { start: "22:00", end: "06:30" },
      timezone: "America/Toronto",
      push_enabled: false,
    });
    expect(res).toEqual({
      ok: true,
      value: {
        categories: { ...ALL_ON, prs: false },
        quiet_hours: { start: "22:00", end: "06:30" },
        timezone: "America/Toronto",
        push_enabled: false,
      },
    });
  });

  it("applies the API defaults for omitted optional fields", () => {
    const res = parseNotificationPreferencesPut({ categories: ALL_ON });
    expect(res).toEqual({
      ok: true,
      value: { categories: ALL_ON, quiet_hours: null, timezone: "UTC", push_enabled: true },
    });
  });

  it("rejects a missing or non-boolean category flag", () => {
    const res = parseNotificationPreferencesPut({ categories: { ...ALL_ON, security: "yes" } });
    expect(res.ok).toBe(false);
    const missing = parseNotificationPreferencesPut({ categories: { prs: true } });
    expect(missing.ok).toBe(false);
  });

  it("rejects malformed quiet hours", () => {
    for (const quiet_hours of [
      { start: "22:00", end: "25:00" },
      { start: "ten pm", end: "06:00" },
      { start: "22:00" },
    ]) {
      const res = parseNotificationPreferencesPut({ categories: ALL_ON, quiet_hours });
      expect(res.ok).toBe(false);
    }
  });

  it("rejects an unknown IANA timezone", () => {
    const res = parseNotificationPreferencesPut({ categories: ALL_ON, timezone: "Not/AZone" });
    expect(res.ok).toBe(false);
  });
});

describe("putNotificationPreferences", () => {
  const prefs = { categories: ALL_ON, quiet_hours: null, timezone: "UTC", push_enabled: true };

  it("sends a full-replace PUT with the quoted If-Match version header", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, { data: { ...prefs, version: 4 }, version: 4, request_id: "req-20" }),
    );
    const out = await putNotificationPreferences("jwt-1", prefs as never, 3, { fetchImpl });
    expect(out.data.version).toBe(4);
    const [url, init] = fetchImpl.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toMatch(/\/v1\/notifications\/preferences$/);
    expect(init.method).toBe("PUT");
    const headers = init.headers as Record<string, string>;
    expect(headers["if-match"]).toBe('"3"');
    expect(JSON.parse(init.body as string)).toEqual(prefs);
  });

  it("sends If-Match \"0\" when creating the row", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, { data: { ...prefs, version: 1 }, version: 1, request_id: "req-21" }),
    );
    await putNotificationPreferences("jwt-1", prefs as never, 0, { fetchImpl });
    const [, init] = fetchImpl.mock.calls[0] as unknown as [string, RequestInit];
    expect((init.headers as Record<string, string>)["if-match"]).toBe('"0"');
  });

  it("propagates the 409 conflict the API returns for a stale version", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(409, {
        code: "conflict",
        message: "Stale version",
        request_id: "req-22",
        field_errors: [],
        current: { ...prefs, version: 7 },
      }),
    );
    const err = (await putNotificationPreferences("jwt-1", prefs as never, 3, { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect(err.status).toBe(409);
    expect(err.code).toBe("conflict");
    expect(err.requestId).toBe("req-22");
  });
});

describe("registerNotificationDevice", () => {
  it("posts a web-platform device token", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(201, {
        data: {
          id: "d-1",
          owner_id: "u-1",
          platform: "web",
          token: "web-sandbox-abc",
          registered_at: "2026-11-28T00:00:00Z",
          revoked_at: null,
          version: 1,
        },
        version: 1,
        request_id: "req-30",
      }),
    );
    const out = await registerNotificationDevice("jwt-1", "web-sandbox-abc", { fetchImpl });
    expect(out.data.platform).toBe("web");
    const [url, init] = fetchImpl.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toMatch(/\/v1\/notifications\/devices$/);
    expect(init.method).toBe("POST");
    expect(JSON.parse(init.body as string)).toEqual({ platform: "web", token: "web-sandbox-abc" });
  });
});

const TEMPLATE_ID = "11111111-2222-4333-8444-555555555555";
const ENROLLMENT_ID = "66666666-7777-4888-8999-000000000000";
const EXERCISE_ID = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";

describe("program template helpers (F19)", () => {
  const template = {
    id: TEMPLATE_ID,
    slug: "fire-12",
    title: "Fire academy prep",
    career_area: "firefighting",
    description: "Conditioning for academy fitness standards.",
    source_label: null,
    source_version: null,
    weeks: 12,
    level: "intermediate",
    version: 2,
  };

  it("listProgramTemplates unwraps the catalog array", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: [template], version: 0, request_id: "p1" }));
    const out = await listProgramTemplates("jwt", { fetchImpl });
    expect(out.data[0].title).toBe("Fire academy prep");
    const [url] = fetchImpl.mock.calls[0] as unknown as [string];
    expect(url).toMatch(/\/v1\/programs$/);
  });

  it("enrollProgram posts a client-generated enrollment id plus idempotency key", async () => {
    const enrollment = {
      id: ENROLLMENT_ID,
      owner_id: "u-1",
      template_id: TEMPLATE_ID,
      plan_id: "pppppppp-1111-4222-8333-444444444444",
      status: "active",
      started_on: "2026-11-28",
      version: 1,
    };
    const fetchImpl = vi.fn(async () => jsonResponse(201, { data: enrollment, version: 1, request_id: "p2" }));
    const out = await enrollProgram("jwt", TEMPLATE_ID, ENROLLMENT_ID, "op-key-1", { fetchImpl });
    expect(out.data.status).toBe("active");
    const [url, init] = fetchImpl.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toMatch(new RegExp(`/v1/programs/${TEMPLATE_ID}/enroll$`));
    expect(init.method).toBe("POST");
    const headers = init.headers as Record<string, string>;
    expect(headers["idempotency-key"]).toBe("op-key-1");
    expect(JSON.parse(init.body as string)).toEqual({ id: ENROLLMENT_ID });
  });

  it("transitionProgramEnrollment sends If-Match and maps complete/drop paths", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, { data: { id: ENROLLMENT_ID, status: "dropped" }, version: 2, request_id: "p3" }),
    );
    await transitionProgramEnrollment("jwt", ENROLLMENT_ID, "dropped", 1, "op-key-2", { fetchImpl });
    const [url, init] = fetchImpl.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toMatch(new RegExp(`/v1/programs/enrollments/${ENROLLMENT_ID}/drop$`));
    expect(init.method).toBe("POST");
    const headers = init.headers as Record<string, string>;
    expect(headers["if-match"]).toBe('"1"');
    expect(headers["idempotency-key"]).toBe("op-key-2");
  });

  it("surfaces the 409 for a duplicate active enrollment", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(409, { code: "conflict", message: "Already enrolled in this program", request_id: "p4", field_errors: [] }),
    );
    const err = (await enrollProgram("jwt", TEMPLATE_ID, ENROLLMENT_ID, "op-key-3", { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect(err.status).toBe(409);
    expect(err.message).toContain("Already enrolled");
  });
});

describe("substitution helpers (F16)", () => {
  it("isSubstituteReason accepts only the contract enum", () => {
    expect(isSubstituteReason("equipment")).toBe(true);
    expect(isSubstituteReason("injury")).toBe(true);
    expect(isSubstituteReason("preference")).toBe(true);
    expect(isSubstituteReason("bored")).toBe(false);
    expect(isSubstituteReason(1)).toBe(false);
  });

  it("listExerciseSubstitutes encodes the id and optional reason filter", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, {
        data: [{ id: "s-1", exercise_id: EXERCISE_ID, name: "Dumbbell row", reason_code: "equipment", note: null, provisional: false }],
        version: 0,
        request_id: "s1",
      }),
    );
    const out = await listExerciseSubstitutes("jwt", EXERCISE_ID, "equipment", { fetchImpl });
    expect(out.data[0].name).toBe("Dumbbell row");
    const [url] = fetchImpl.mock.calls[0] as unknown as [string];
    expect(url).toMatch(new RegExp(`/v1/exercises/${EXERCISE_ID}/substitutes\\?reason=equipment$`));
  });

  it("listExerciseSubstitutes omits the query when no reason is given", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: [], version: 0, request_id: "s2" }));
    await listExerciseSubstitutes("jwt", EXERCISE_ID, undefined, { fetchImpl });
    const [url] = fetchImpl.mock.calls[0] as unknown as [string];
    expect(url).toMatch(new RegExp(`/v1/exercises/${EXERCISE_ID}/substitutes$`));
  });

  it("substitutePlanExercise posts to_exercise_id with If-Match and idempotency key", async () => {
    const result = {
      entry: { id: "e-1", plan_day_id: "d-1", exercise_id: EXERCISE_ID, position: 0, target_sets: 3, rep_min: 8, rep_max: 12, rest_seconds: 90, version: 1 },
      substitution: { id: "sub-1", plan_exercise_id: "e-1", from_exercise_id: "f-1", to_exercise_id: EXERCISE_ID, reason_code: "equipment", created_at: "2026-11-28T00:00:00Z" },
    };
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: result, version: 5, request_id: "s3" }));
    const out = await substitutePlanExercise("jwt", "plan-1", "entry-1", EXERCISE_ID, 4, "op-key-9", "injury", { fetchImpl });
    expect(out.version).toBe(5);
    const [url, init] = fetchImpl.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toMatch(/\/v1\/plans\/plan-1\/exercises\/entry-1\/substitute$/);
    expect(init.method).toBe("POST");
    const headers = init.headers as Record<string, string>;
    expect(headers["if-match"]).toBe('"4"');
    expect(headers["idempotency-key"]).toBe("op-key-9");
    expect(JSON.parse(init.body as string)).toEqual({ to_exercise_id: EXERCISE_ID, reason_code: "injury" });
  });

  it("substitutePlanExercise omits reason_code when not chosen", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: {}, version: 1, request_id: "s4" }));
    await substitutePlanExercise("jwt", "plan-1", "entry-1", EXERCISE_ID, 4, "op-key-10", undefined, { fetchImpl });
    const [, init] = fetchImpl.mock.calls[0] as unknown as [string, RequestInit];
    expect(JSON.parse(init.body as string)).toEqual({ to_exercise_id: EXERCISE_ID });
  });

  it("propagates the 409 stale-version conflict", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(409, { code: "conflict", message: "Stale version", request_id: "s5", field_errors: [] }),
    );
    const err = (await substitutePlanExercise("jwt", "plan-1", "entry-1", EXERCISE_ID, 4, "op-key-11", undefined, { fetchImpl }).catch(
      (e: unknown) => e,
    )) as ApiError;
    expect(err.status).toBe(409);
    expect(err.code).toBe("conflict");
  });
});

describe("recovery + readiness helpers (F37/F38)", () => {
  it("getRecoveryMap unwraps muscles + disclaimer", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, {
        data: {
          muscles: [{ muscle: "chest", status: "recovering", score: 62, basis: "recent load" }],
          disclaimer: "Estimated from training history and check-ins — not a measurement of recovery.",
        },
        version: 0,
        request_id: "r1",
      }),
    );
    const out = await getRecoveryMap("jwt", { fetchImpl });
    expect(out.data.muscles[0].muscle).toBe("chest");
    expect(out.data.disclaimer).toContain("not a measurement");
    const [url] = fetchImpl.mock.calls[0] as unknown as [string];
    expect(url).toMatch(/\/v1\/recovery\/map$/);
  });

  it("getRecoveryCheckin hits the dated path", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, {
        data: { id: "c-1", owner_id: "u-1", local_date: "2026-11-28", sleep_hours: 7.5, energy: 4, soreness: 2, pain_reported: false, version: 1 },
        version: 1,
        request_id: "r2",
      }),
    );
    const out = await getRecoveryCheckin("jwt", "2026-11-28", { fetchImpl });
    expect(out.data.sleep_hours).toBe(7.5);
    const [url] = fetchImpl.mock.calls[0] as unknown as [string];
    expect(url).toMatch(/\/v1\/recovery\/checkins\/2026-11-28$/);
  });

  it("submitRecoveryCheckin omits null signals and sends pain_reported + idempotency key", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(201, {
        data: {
          checkin_id: "c-1",
          readiness: {
            status: "scored",
            score: 72,
            label: "high",
            confidence: 0.6,
            missing: ["soreness"],
            stop_guidance: false,
            explanation: "Based on sleep, energy (missing: soreness).",
            recorded_at: "2026-11-28T08:00:00Z",
          },
        },
        version: 1,
        request_id: "r3",
      }),
    );
    const out = await submitRecoveryCheckin(
      "jwt",
      { id: "c-1", local_date: "2026-11-28", sleep_hours: 7.5, energy: 4, soreness: null, pain_reported: false },
      "op-key-20",
      { fetchImpl },
    );
    expect(out.data.readiness.label).toBe("high");
    const [url, init] = fetchImpl.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toMatch(/\/v1\/recovery\/checkins$/);
    expect((init.headers as Record<string, string>)["idempotency-key"]).toBe("op-key-20");
    const body = JSON.parse(init.body as string) as Record<string, unknown>;
    expect(body).toEqual({ id: "c-1", local_date: "2026-11-28", sleep_hours: 7.5, energy: 4, pain_reported: false });
    expect("soreness" in body).toBe(false);
  });
});

describe("parseCheckinInput", () => {
  it("maps blank fields to null and defaults pain_reported to false", () => {
    expect(parseCheckinInput({ local_date: "2026-11-28", sleep_hours: "", energy: "", soreness: "" })).toEqual({
      ok: true,
      value: { local_date: "2026-11-28", sleep_hours: null, energy: null, soreness: null, pain_reported: false },
    });
  });

  it("accepts a full check-in", () => {
    expect(parseCheckinInput({ local_date: "2026-11-28", sleep_hours: "7.5", energy: "4", soreness: "2", pain_reported: true })).toEqual({
      ok: true,
      value: { local_date: "2026-11-28", sleep_hours: 7.5, energy: 4, soreness: 2, pain_reported: true },
    });
  });

  it("rejects invalid dates and out-of-range signals", () => {
    expect(parseCheckinInput({ local_date: "2026-02-31", sleep_hours: 8 }).ok).toBe(false);
    expect(parseCheckinInput({ local_date: "2026-11-28", sleep_hours: 25 }).ok).toBe(false);
    expect(parseCheckinInput({ local_date: "2026-11-28", energy: 0 }).ok).toBe(false);
    expect(parseCheckinInput({ local_date: "2026-11-28", energy: 6 }).ok).toBe(false);
    expect(parseCheckinInput({ local_date: "2026-11-28", soreness: 2.5 }).ok).toBe(false);
    expect(parseCheckinInput({ local_date: "2026-11-28", pain_reported: "yes" }).ok).toBe(false);
  });
});

describe("progression suggestion helpers (F17)", () => {
  it("parseSuggestInput validates uuid + rep range", () => {
    expect(
      parseSuggestInput({ exercise_id: EXERCISE_ID, rep_min: "8", rep_max: "12", pain_reported: false }),
    ).toEqual({ ok: true, value: { exercise_id: EXERCISE_ID, rep_min: 8, rep_max: 12, pain_reported: false } });
    expect(parseSuggestInput({ exercise_id: "nope", rep_min: 8, rep_max: 12 }).ok).toBe(false);
    expect(parseSuggestInput({ exercise_id: EXERCISE_ID, rep_min: 12, rep_max: 8 }).ok).toBe(false);
    expect(parseSuggestInput({ exercise_id: EXERCISE_ID, rep_min: 0, rep_max: 8 }).ok).toBe(false);
    expect(parseSuggestInput({ exercise_id: EXERCISE_ID, rep_min: 8, rep_max: 101 }).ok).toBe(false);
    expect(parseSuggestInput({ exercise_id: EXERCISE_ID, rep_min: 8, rep_max: 12, pain_reported: "maybe" }).ok).toBe(false);
  });

  it("suggestProgression posts the validated body without an idempotency key", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, {
        data: {
          action: "increase",
          weightKg: 82.5,
          reason: "You reached 12 reps on every top-weight set.",
          confidence: "high",
          disclaimer: "Advisory only. No change is applied without your confirmation.",
        },
        version: 0,
        request_id: "g1",
      }),
    );
    const input = { exercise_id: EXERCISE_ID, rep_min: 8, rep_max: 12, pain_reported: false };
    const out = await suggestProgression("jwt", input, { fetchImpl });
    expect(out.data.action).toBe("increase");
    const [url, init] = fetchImpl.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toMatch(/\/v1\/progression\/suggest$/);
    expect(init.method).toBe("POST");
    expect(JSON.parse(init.body as string)).toEqual(input);
    expect((init.headers as Record<string, string>)["idempotency-key"]).toBeUndefined();
  });
});

const PROTOCOLS: AssessmentProtocol[] = [
  { code: "pushup_max", name: "Max push-ups", metric: "reps", direction: "higher", min: 0, max: 300, instructions: "Full range push-ups to technical failure, one set, rested." },
  { code: "plank_hold", name: "Plank hold", metric: "seconds", direction: "higher", min: 0, max: 3600, instructions: "Elbow plank until form breaks." },
];

const RESULT_ID = "99999999-8888-4777-8666-555555555555";

describe("assessment helpers (F30)", () => {
  it("listAssessmentProtocols hits /v1/assessments/protocols", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: { protocols: PROTOCOLS }, version: 0, request_id: "a1" }));
    const out = await listAssessmentProtocols("jwt", { fetchImpl });
    expect(out.data.protocols[0].code).toBe("pushup_max");
    const [url] = fetchImpl.mock.calls[0] as unknown as [string];
    expect(url).toMatch(/\/v1\/assessments\/protocols$/);
  });

  it("listAssessments encodes the optional protocol filter", async () => {
    const row = {
      id: RESULT_ID,
      protocol: "pushup_max",
      value: 42,
      metric: "reps",
      conditions: { fatigued: true },
      local_date: "2026-11-28",
      created_at: "2026-11-28T10:00:00Z",
      version: 1,
    };
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: { results: [row] }, version: 0, request_id: "a2" }));
    const out = await listAssessments("jwt", "pushup_max", { fetchImpl });
    expect(out.data.results[0].value).toBe(42);
    const [url] = fetchImpl.mock.calls[0] as unknown as [string];
    expect(url).toMatch(/\/v1\/assessments\?protocol=pushup_max$/);
  });

  it("createAssessment posts the contract body with an idempotency key", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(201, {
        data: { id: RESULT_ID, protocol: "pushup_max", value: 42, metric: "reps", conditions: { fatigued: true, notes: "after shift" }, local_date: "2026-11-28", created_at: "2026-11-28T10:00:00Z", version: 1 },
        version: 1,
        request_id: "a3",
      }),
    );
    const out = await createAssessment(
      "jwt",
      { id: RESULT_ID, protocol: "pushup_max", value: 42, local_date: "2026-11-28", conditions: { fatigued: true, notes: "after shift" } },
      "op-key-40",
      { fetchImpl },
    );
    expect(out.data.protocol).toBe("pushup_max");
    const [url, init] = fetchImpl.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toMatch(/\/v1\/assessments$/);
    expect(init.method).toBe("POST");
    expect((init.headers as Record<string, string>)["idempotency-key"]).toBe("op-key-40");
    expect(JSON.parse(init.body as string)).toEqual({
      id: RESULT_ID,
      protocol: "pushup_max",
      value: 42,
      local_date: "2026-11-28",
      conditions: { fatigued: true, notes: "after shift" },
    });
  });

  it("createAssessment omits the conditions key when it is empty", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(201, { data: {}, version: 1, request_id: "a4" }));
    await createAssessment("jwt", { id: RESULT_ID, protocol: "plank_hold", value: 90, local_date: "2026-11-28", conditions: {} }, "op-key-41", {
      fetchImpl,
    });
    const [, init] = fetchImpl.mock.calls[0] as unknown as [string, RequestInit];
    expect(JSON.parse(init.body as string)).toEqual({ id: RESULT_ID, protocol: "plank_hold", value: 90, local_date: "2026-11-28" });
  });

  it("compareAssessments hits /v1/assessments/:protocol/compare", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, {
        data: { status: "compared", protocol: "pushup_max", latest: 45, previous: 42, delta: 3, improved: true, caveat: null },
        version: 0,
        request_id: "a5",
      }),
    );
    const out = await compareAssessments("jwt", "pushup_max", { fetchImpl });
    expect(out.data).toMatchObject({ status: "compared", delta: 3, improved: true });
    const [url] = fetchImpl.mock.calls[0] as unknown as [string];
    expect(url).toMatch(/\/v1\/assessments\/pushup_max\/compare$/);
  });

  it("compareAssessments surfaces the 404 the API returns for no history", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(404, { code: "not_found", message: "No results for this protocol", request_id: "a6", field_errors: [] }),
    );
    const err = (await compareAssessments("jwt", "pushup_max", { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err.status).toBe(404);
  });

  it("deleteAssessment sends DELETE with an idempotency key", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: { id: RESULT_ID, deleted: true }, version: 0, request_id: "a7" }));
    const out = await deleteAssessment("jwt", RESULT_ID, "op-key-42", { fetchImpl });
    expect(out.data.deleted).toBe(true);
    const [url, init] = fetchImpl.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toMatch(new RegExp(`/v1/assessments/${RESULT_ID}$`));
    expect(init.method).toBe("DELETE");
    expect((init.headers as Record<string, string>)["idempotency-key"]).toBe("op-key-42");
  });
});

describe("parseAssessmentInput", () => {
  it("accepts a valid result and trims notes", () => {
    expect(
      parseAssessmentInput({ protocol: "pushup_max", value: "42", local_date: "2026-11-28", fatigued: true, notes: "  after shift  " }, PROTOCOLS),
    ).toEqual({
      ok: true,
      value: { protocol: "pushup_max", value: 42, local_date: "2026-11-28", conditions: { fatigued: true, notes: "after shift" } },
    });
  });

  it("drops blank notes and a false fatigued flag from conditions", () => {
    expect(parseAssessmentInput({ protocol: "plank_hold", value: 90, local_date: "2026-11-28", notes: "   " }, PROTOCOLS)).toEqual({
      ok: true,
      value: { protocol: "plank_hold", value: 90, local_date: "2026-11-28", conditions: {} },
    });
  });

  it("rejects unknown protocols, out-of-range values and bad dates", () => {
    expect(parseAssessmentInput({ protocol: "1rm_deadlift", value: 100, local_date: "2026-11-28" }, PROTOCOLS).ok).toBe(false);
    expect(parseAssessmentInput({ protocol: "pushup_max", value: 301, local_date: "2026-11-28" }, PROTOCOLS).ok).toBe(false);
    expect(parseAssessmentInput({ protocol: "pushup_max", value: "lots", local_date: "2026-11-28" }, PROTOCOLS).ok).toBe(false);
    expect(parseAssessmentInput({ protocol: "pushup_max", value: 42, local_date: "2026-02-31" }, PROTOCOLS).ok).toBe(false);
    expect(parseAssessmentInput({ protocol: "pushup_max", value: 42, local_date: "2026-11-28", fatigued: "yes" }, PROTOCOLS).ok).toBe(false);
    expect(parseAssessmentInput({ protocol: "pushup_max", value: 42, local_date: "2026-11-28", notes: "x".repeat(501) }, PROTOCOLS).ok).toBe(false);
  });
});
