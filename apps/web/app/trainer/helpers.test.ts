import { describe, expect, it } from "vitest";
import { ApiError, isTrainerAccessDenied, isTrainerLinkStatus, isUuid, TRAINER_LINK_STATUSES } from "../../lib/api";

describe("isUuid", () => {
  it("accepts canonical 8-4-4-4-12 UUIDs (any case)", () => {
    expect(isUuid("6f3c2d4a-1111-4222-8333-9a0b1c2d3e4f")).toBe(true);
    expect(isUuid("6F3C2D4A-1111-4222-8333-9A0B1C2D3E4F")).toBe(true);
    expect(isUuid("00000000-0000-0000-0000-000000000000")).toBe(true);
  });

  it("rejects non-UUID input", () => {
    for (const bad of [
      "6f3c2d4a-1111-4222-8333-9a0b1c2d3e4", // too short
      "6f3c2d4a1111422283339a0b1c2d3e4f", // no dashes
      "6f3c2d4a-1111-4222-8333-9a0b1c2d3e4f-extra",
      "not-a-uuid",
      "user@example.com",
      "",
      " 6f3c2d4a-1111-4222-8333-9a0b1c2d3e4f", // leading space — the form trims before validating
      42,
      null,
      undefined,
      {},
    ]) {
      expect(isUuid(bad)).toBe(false);
    }
  });
});

describe("isTrainerLinkStatus", () => {
  it("accepts exactly the contract statuses", () => {
    for (const s of TRAINER_LINK_STATUSES) expect(isTrainerLinkStatus(s)).toBe(true);
    for (const s of ["accepted", "declined", "ACTIVE", "", 1, null, undefined]) expect(isTrainerLinkStatus(s)).toBe(false);
  });
});

describe("isTrainerAccessDenied", () => {
  it("is true for 401/403/404 ApiErrors and false otherwise", () => {
    expect(isTrainerAccessDenied(new ApiError(401, "unauthenticated", "x"))).toBe(true);
    expect(isTrainerAccessDenied(new ApiError(403, "forbidden", "x"))).toBe(true);
    expect(isTrainerAccessDenied(new ApiError(404, "not_found", "x"))).toBe(true);
    expect(isTrainerAccessDenied(new ApiError(409, "conflict", "x"))).toBe(false);
    expect(isTrainerAccessDenied(new ApiError(422, "validation_failed", "x"))).toBe(false);
    expect(isTrainerAccessDenied(new Error("x"))).toBe(false);
    expect(isTrainerAccessDenied("unauthenticated")).toBe(false);
    expect(isTrainerAccessDenied(null)).toBe(false);
  });
});
