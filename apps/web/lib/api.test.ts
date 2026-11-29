import { describe, expect, it, vi } from "vitest";
import {
  ApiError,
  apiFetch,
  consentPayload,
  DELETION_CONFIRMATION,
  deletionConfirmed,
  PRIVACY_POLICY_VERSION,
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
