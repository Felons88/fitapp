import { describe, expect, it, vi } from "vitest";
import {
  ApiError,
  apiFetch,
  consentPayload,
  DELETION_CONFIRMATION,
  deletionConfirmed,
  NOTIFICATION_CATEGORIES,
  parseNotificationPreferencesPut,
  PRIVACY_POLICY_VERSION,
  putNotificationPreferences,
  registerNotificationDevice,
  requestDeletion,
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
