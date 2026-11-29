import { describe, expect, it, vi } from "vitest";
import {
  acceptMyTrainerLink,
  ApiError,
  endMyTrainerLink,
  endTrainerClientLink,
  getMyTrainerLinks,
  getTrainerClientSummary,
  inviteTrainerClient,
  isTrainerAccessDenied,
  listTrainerClients,
  type TrainerLink,
} from "../../lib/api";

const jsonResponse = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

const call = (fetchImpl: ReturnType<typeof vi.fn>, n = 0) => fetchImpl.mock.calls[n] as unknown as [string, RequestInit];

const LINK: TrainerLink = {
  id: "6f3c2d4a-1111-4222-8333-9a0b1c2d3e4f",
  trainer_id: "7a4b3c2d-2222-4333-8444-1b2c3d4e5f6a",
  client_id: "8b5c4d3e-3333-4444-9555-2c3d4e5f6a7b",
  status: "pending",
  share_details: false,
  created_at: "2026-11-28T00:00:00Z",
  version: 1,
};

describe("inviteTrainerClient", () => {
  it("posts {id, client_id} with an idempotency key and unwraps the 201 envelope", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(201, { data: LINK, version: 1, request_id: "req-t1" }),
    );
    const out = await inviteTrainerClient("jwt-trainer", LINK.client_id, LINK.id, "idem-key-1", { fetchImpl });
    expect(out.data).toEqual(LINK);
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(/\/v1\/trainer\/clients\/invite$/);
    expect(init.method).toBe("POST");
    const headers = init.headers as Record<string, string>;
    expect(headers.authorization).toBe("Bearer jwt-trainer");
    expect(headers["idempotency-key"]).toBe("idem-key-1");
    expect(JSON.parse(init.body as string)).toEqual({ id: LINK.id, client_id: LINK.client_id });
  });

  it("surfaces the 409 the API returns when a live link already exists", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(409, { code: "conflict", message: "Trainer link already exists", request_id: "req-t2", field_errors: [] }),
    );
    const err = (await inviteTrainerClient("jwt-trainer", LINK.client_id, LINK.id, "idem-key-2", { fetchImpl }).catch(
      (e: unknown) => e,
    )) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect(err.status).toBe(409);
    expect(err.code).toBe("conflict");
    expect(isTrainerAccessDenied(err)).toBe(false);
  });

  it("surfaces the 422 field error for inviting yourself", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(422, {
        code: "validation_failed",
        message: "Invalid request",
        request_id: "req-t3",
        field_errors: [{ field: "client_id", message: "cannot link yourself" }],
      }),
    );
    const err = (await inviteTrainerClient("jwt-trainer", LINK.client_id, LINK.id, "idem-key-3", { fetchImpl }).catch(
      (e: unknown) => e,
    )) as ApiError;
    expect(err.status).toBe(422);
    expect(err.fieldErrors).toEqual([{ field: "client_id", message: "cannot link yourself" }]);
  });
});

describe("listTrainerClients", () => {
  it("unwraps the link array for the caller", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: [LINK], version: 0, request_id: "req-t4" }));
    const out = await listTrainerClients("jwt-trainer", { fetchImpl });
    expect(out.data).toHaveLength(1);
    expect(out.data[0]?.status).toBe("pending");
    expect(call(fetchImpl)[0]).toMatch(/\/v1\/trainer\/clients$/);
  });

  it("the 403 for a non-trainer caller is a gate state", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(403, { code: "forbidden", message: "Not permitted", request_id: "req-t5", field_errors: [] }),
    );
    const err = (await listTrainerClients("jwt-member", { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect(err.status).toBe(403);
    expect(isTrainerAccessDenied(err)).toBe(true);
  });
});

describe("getTrainerClientSummary", () => {
  const summary = {
    client_id: LINK.client_id,
    share_details: false,
    workouts_30d: 7,
    last_active_at: "2026-11-27T10:00:00Z",
    current_streak_days: 3,
    recent_sessions: [],
  };

  it("unwraps the aggregate summary projection", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: summary, version: 0, request_id: "req-t6" }));
    const out = await getTrainerClientSummary("jwt-trainer", LINK.id, { fetchImpl });
    expect(out.data).toEqual(summary);
    expect(call(fetchImpl)[0]).toMatch(new RegExp(`/v1/trainer/clients/${LINK.id}/summary$`));
  });

  it("the 403 for a link outside the caller's scope is a gate state", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(403, { code: "forbidden", message: "Not permitted", request_id: "req-t7", field_errors: [] }),
    );
    const err = (await getTrainerClientSummary("jwt-trainer", LINK.id, { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err.status).toBe(403);
    expect(isTrainerAccessDenied(err)).toBe(true);
  });

  it("parses an RFC 7807 problem+json 404 from an intermediary as a gate state", async () => {
    const fetchImpl = vi.fn(
      async () =>
        new Response(JSON.stringify({ type: "about:blank", title: "Not Found", status: 404, detail: "No such link" }), {
          status: 404,
          headers: { "content-type": "application/problem+json" },
        }),
    );
    const err = (await getTrainerClientSummary("jwt-trainer", LINK.id, { fetchImpl }).catch((e: unknown) => e)) as ApiError;
    expect(err.status).toBe(404);
    expect(err.code).toBe("not_found");
    expect(err.message).toBe("No such link");
    expect(isTrainerAccessDenied(err)).toBe(true);
  });
});

describe("endTrainerClientLink", () => {
  it("posts to the trainer-side end endpoint with an idempotency key", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, { data: { ...LINK, status: "ended" }, version: 2, request_id: "req-t8" }),
    );
    const out = await endTrainerClientLink("jwt-trainer", LINK.id, "idem-key-4", { fetchImpl });
    expect(out.data.status).toBe("ended");
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(new RegExp(`/v1/trainer/clients/${LINK.id}/end$`));
    expect(init.method).toBe("POST");
    expect((init.headers as Record<string, string>)["idempotency-key"]).toBe("idem-key-4");
  });
});

describe("getMyTrainerLinks", () => {
  it("unwraps the client-side view into incoming/active/ended", async () => {
    const view = { incoming: [LINK], active: [], ended: [] };
    const fetchImpl = vi.fn(async () => jsonResponse(200, { data: view, version: 0, request_id: "req-t9" }));
    const out = await getMyTrainerLinks("jwt-client", { fetchImpl });
    expect(out.data).toEqual(view);
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(/\/v1\/me\/trainer$/);
    expect((init.headers as Record<string, string>).authorization).toBe("Bearer jwt-client");
  });
});

describe("acceptMyTrainerLink", () => {
  it("posts {link_id, share_details} with an idempotency key", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, { data: { ...LINK, status: "active", share_details: true }, version: 2, request_id: "req-t10" }),
    );
    const out = await acceptMyTrainerLink("jwt-client", { linkId: LINK.id, shareDetails: true }, "idem-key-5", { fetchImpl });
    expect(out.data.status).toBe("active");
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(/\/v1\/me\/trainer\/accept$/);
    expect(init.method).toBe("POST");
    expect((init.headers as Record<string, string>)["idempotency-key"]).toBe("idem-key-5");
    expect(JSON.parse(init.body as string)).toEqual({ link_id: LINK.id, share_details: true });
  });

  it("omits body keys that are undefined (link_id defaults server-side)", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, { data: { ...LINK, status: "active" }, version: 2, request_id: "req-t11" }),
    );
    await acceptMyTrainerLink("jwt-client", {}, "idem-key-6", { fetchImpl });
    expect(JSON.parse(call(fetchImpl)[1].body as string)).toEqual({});
  });
});

describe("endMyTrainerLink", () => {
  it("posts {link_id} to the client-side end endpoint", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse(200, { data: { ...LINK, status: "ended" }, version: 2, request_id: "req-t12" }),
    );
    const out = await endMyTrainerLink("jwt-client", LINK.id, "idem-key-7", { fetchImpl });
    expect(out.data.status).toBe("ended");
    const [url, init] = call(fetchImpl);
    expect(url).toMatch(/\/v1\/me\/trainer\/end$/);
    expect(init.method).toBe("POST");
    expect(JSON.parse(init.body as string)).toEqual({ link_id: LINK.id });
  });
});
