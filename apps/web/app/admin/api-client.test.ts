import { describe, expect, it, vi } from "vitest";
import {
  ADMIN_AUDIT_MAX_LIMIT,
  ADMIN_AUDIT_PAGE_SIZE,
  ADMIN_USERS_PAGE_SIZE,
  ApiError,
  auditWindowForPage,
  getAdminStats,
  getAdminUser,
  isAdminAccessDenied,
  isAppRole,
  listAdminAuditLog,
  listAdminDeletions,
  listAdminUsers,
  parseAdminPage,
  setAdminUserRole,
} from "../../lib/api";

const jsonResponse = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

const call = (fetchImpl: ReturnType<typeof vi.fn>, n = 0) => fetchImpl.mock.calls[n] as unknown as [string, RequestInit];

describe("isAppRole", () => {
  it("accepts exactly the contract roles", () => {
    for (const r of ["member", "trainer", "admin", "support"]) expect(isAppRole(r)).toBe(true);
    for (const r of ["owner", "root", "ADMIN", "", 1, null, undefined]) expect(isAppRole(r)).toBe(false);
  });
});

describe("parseAdminPage", () => {
  it("normalizes ?page= to a 1-based integer, defaulting to 1", () => {
    expect(parseAdminPage("3")).toBe(3);
    expect(parseAdminPage(undefined)).toBe(1);
    expect(parseAdminPage(["2", "9"])).toBe(2);
    for (const bad of ["0", "-2", "1.5", "abc", ""]) expect(parseAdminPage(bad)).toBe(1);
  });
});

describe("auditWindowForPage", () => {
  it("scales limit by page and caps at the API maximum", () => {
    expect(auditWindowForPage(1)).toEqual({ limit: ADMIN_AUDIT_PAGE_SIZE, offset: 0 });
    expect(auditWindowForPage(3)).toEqual({ limit: 150, offset: 100 });
    expect(auditWindowForPage(99).limit).toBe(ADMIN_AUDIT_MAX_LIMIT);
    expect(auditWindowForPage(0).limit).toBe(ADMIN_AUDIT_PAGE_SIZE);
  });
});

describe("isAdminAccessDenied", () => {
  it("is true for 401/403 ApiErrors and false otherwise", () => {
    expect(isAdminAccessDenied(new ApiError(401, "unauthenticated", "x"))).toBe(true);
    expect(isAdminAccessDenied(new ApiError(403, "forbidden", "x"))).toBe(true);
    expect(isAdminAccessDenied(new ApiError(409, "conflict", "x"))).toBe(false);
    expect(isAdminAccessDenied(new Error("x"))).toBe(false);
  });
});

describe("getAdminStats", () => {
  it("unwraps the envelope and sends the bearer token", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, {
        data: { users_total: 12, users_by_tier: { free: 9, pro: 3 }, workouts_last_30d: 41 },
        version: 0,
        request_id: "req-a1",
      }),
    );
    const out = await getAdminStats("jwt-admin", { fetchImpl });
    expect(out.data).toEqual({ users_total: 12, users_by_tier: { free: 9, pro: 3 }, workouts_last_30d: 41 });
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(/\/v1\/admin\/stats$/);
    expect((init.headers as Record<string, string>).authorization).toBe("Bearer jwt-admin");
  });

  it("surfaces the 403 the API returns for non-admin callers", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(403, { code: "forbidden", message: "Not permitted", request_id: "req-a2", field_errors: [] }),
    );
    const err = (await getAdminStats("jwt-member", { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect(err.status).toBe(403);
    expect(err.code).toBe("forbidden");
    expect(isAdminAccessDenied(err)).toBe(true);
  });
});

describe("listAdminUsers", () => {
  it("requests the given page at the fixed page size", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, {
        data: { users: [{ id: "u-1", email: "a@b.c", created_at: "2026-01-01T00:00:00Z", tier: "free" }], total: 26, page: 2, page_size: 25 },
        version: 0,
        request_id: "req-a3",
      }),
    );
    const out = await listAdminUsers("jwt-admin", 2, { fetchImpl });
    expect(out.data.total).toBe(26);
    const [url] = call(fetchImpl);
    expect(url).toMatch(new RegExp(`/v1/admin/users\\?page=2&page_size=${ADMIN_USERS_PAGE_SIZE}$`));
  });

  it("clamps a non-positive page to 1", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: { users: [], total: 0, page: 1, page_size: 25 }, version: 0 }));
    await listAdminUsers("jwt-admin", -4, { fetchImpl });
    expect(call(fetchImpl)[0]).toMatch(/page=1/);
  });
});

describe("getAdminUser", () => {
  it("fetches the detail projection for the id", async () => {
    const detail = {
      id: "6f3c2d4a-1111-4222-8333-9a0b1c2d3e4f",
      email: "a@b.c",
      created_at: "2026-01-01T00:00:00Z",
      roles: ["admin"],
      profile: { display_name: "A", unit_system: "metric" },
      entitlement: { tier: "pro", source: "stripe", expires_at: null },
      deletion: null,
    };
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: detail, version: 0, request_id: "req-a4" }));
    const out = await getAdminUser("jwt-admin", detail.id, { fetchImpl });
    expect(out.data.roles).toEqual(["admin"]);
    expect(call(fetchImpl)[0]).toMatch(new RegExp(`/v1/admin/users/${detail.id}$`));
  });
});

describe("listAdminAuditLog", () => {
  it("passes the limit through and caps it at the API maximum", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, { data: [{ id: 5, actor_id: null, action: "role.grant", target: "u-1", detail: {}, created_at: "2026-11-28T00:00:00Z" }], version: 0 }),
    );
    const out = await listAdminAuditLog("jwt-admin", 50, { fetchImpl });
    expect(out.data[0]?.action).toBe("role.grant");
    expect(call(fetchImpl)[0]).toMatch(/\/v1\/admin\/audit-log\?limit=50$/);

    await listAdminAuditLog("jwt-admin", 5000, { fetchImpl });
    expect(call(fetchImpl, 1)[0]).toMatch(new RegExp(`limit=${ADMIN_AUDIT_MAX_LIMIT}$`));
  });
});

describe("listAdminDeletions", () => {
  it("unwraps the deletion rows", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, {
        data: [{ id: "d-1", owner_id: "u-1", status: "tombstoned", requested_at: "2026-11-28T00:00:00Z", completed_at: null }],
        version: 0,
        request_id: "req-a5",
      }),
    );
    const out = await listAdminDeletions("jwt-admin", { fetchImpl });
    expect(out.data).toHaveLength(1);
    expect(call(fetchImpl)[0]).toMatch(/\/v1\/admin\/deletions$/);
  });
});

describe("setAdminUserRole", () => {
  const uid = "6f3c2d4a-1111-4222-8333-9a0b1c2d3e4f";
  const key = "7a4b3c2d-2222-4333-8444-1b2c3d4e5f6a";

  it("posts {role} with an idempotency key", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, { data: { user_id: uid, roles: ["support"] }, version: 0, request_id: "req-a6" }),
    );
    const out = await setAdminUserRole("jwt-admin", uid, "support", key, { fetchImpl });
    expect(out.data.roles).toEqual(["support"]);
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(new RegExp(`/v1/admin/users/${uid}/role$`));
    expect(init.method).toBe("POST");
    const headers = init.headers as Record<string, string>;
    expect(headers["idempotency-key"]).toBe(key);
    expect(JSON.parse(init.body as string)).toEqual({ role: "support" });
  });

  it("surfaces the re-auth 401 the API returns for stale admin sessions", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(401, { code: "unauthenticated", message: "Recent sign-in required for role changes", request_id: "req-a7", field_errors: [] }),
    );
    const err = (await setAdminUserRole("jwt-admin", uid, "admin", key, { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect(err.reauthRequired).toBe(true);
    expect(err.message).toContain("Recent sign-in");
  });

  it("surfaces the 409 the API returns when demoting the last admin", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(409, { code: "conflict", message: "Resource is closed", request_id: "req-a8", field_errors: [] }),
    );
    const err = (await setAdminUserRole("jwt-admin", uid, "member", key, { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect(err.status).toBe(409);
    expect(err.code).toBe("conflict");
    expect(isAdminAccessDenied(err)).toBe(false);
  });

  it("parses an RFC 7807 problem+json denial from an intermediary", async () => {
    const fetchImpl = vi.fn(async () =>
      new Response(JSON.stringify({ type: "about:blank", title: "Forbidden", status: 403, detail: "Admin role required" }), {
        status: 403,
        headers: { "content-type": "application/problem+json" },
      }),
    );
    const err = (await setAdminUserRole("jwt-admin", uid, "trainer", key, { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err.status).toBe(403);
    expect(err.code).toBe("forbidden");
    expect(err.message).toBe("Admin role required");
    expect(isAdminAccessDenied(err)).toBe(true);
  });
});
