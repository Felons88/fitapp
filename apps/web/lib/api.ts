/**
 * Typed fetch helpers for the RepSense API.
 *
 * Success responses use the API envelope `{ data, version, request_id }`.
 * Errors use the API's Problem schema `{ code, message, request_id, field_errors }`
 * (see packages/contracts/src/common.ts); RFC 7807 problem+json fields are also
 * accepted so the parser stays correct behind intermediaries.
 *
 * This module is intentionally free of Next.js imports so it can be unit-tested
 * with a stubbed `fetch`.
 */

export const API_URL = process.env.API_URL ?? "http://127.0.0.1:54321";

/** Version of the privacy policy text the settings center records consent against. */
export const PRIVACY_POLICY_VERSION = "2026-11";

/** Mirrors `ConsentPurpose` in packages/contracts/src/privacy.ts. */
export const CONSENT_PURPOSES = [
  "camera_local",
  "voice_cloud",
  "food_photo_cloud",
  "video_cloud",
  "coach_memory",
  "analytics",
  "trainer_share",
  "wearable_sync",
] as const;
export type ConsentPurpose = (typeof CONSENT_PURPOSES)[number];

export function isConsentPurpose(value: unknown): value is ConsentPurpose {
  return typeof value === "string" && (CONSENT_PURPOSES as readonly string[]).includes(value);
}

export type ConsentState = {
  purpose: ConsentPurpose;
  granted: boolean;
  policy_version: string;
  recorded_at: string;
};

export type DeletionStatus = {
  id: string;
  status: "tombstoned" | "processing" | "completed" | "failed";
  requested_at: string;
  completed_at: string | null;
};

export type Entitlement = {
  tier: string;
  source: string;
  expires_at: string | null;
  limits: Record<string, number>;
  used: Record<string, number>;
  period: string;
};

export type DataExport = {
  exported_at: string;
  profile: unknown[];
  workouts: unknown[];
  sets: unknown[];
  rep_events: unknown[];
  consents: unknown[];
  entitlement: unknown[];
  usage: unknown[];
};

export type Envelope<T> = { data: T; version: number; requestId: string };

export type FieldError = { field: string; message: string };

/** Normalized API problem details. */
export class ApiError extends Error {
  readonly status: number;
  readonly code: string;
  readonly requestId: string | null;
  readonly fieldErrors: FieldError[];

  constructor(status: number, code: string, message: string, requestId: string | null = null, fieldErrors: FieldError[] = []) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.code = code;
    this.requestId = requestId;
    this.fieldErrors = fieldErrors;
  }

  /** The deletion endpoint returns 401 `unauthenticated` when the JWT is older than the re-auth window. */
  get reauthRequired(): boolean {
    return this.status === 401 && this.code === "unauthenticated";
  }
}

type UnknownRecord = Record<string, unknown>;

const isRecord = (v: unknown): v is UnknownRecord => typeof v === "object" && v !== null;

const DEFAULT_CODES: Record<number, string> = {
  400: "validation_failed",
  401: "unauthenticated",
  403: "forbidden",
  404: "not_found",
  409: "conflict",
  422: "validation_failed",
  429: "rate_limited",
  503: "unavailable",
};

/**
 * Parse an error response into an {@link ApiError}. Handles the API Problem
 * schema, RFC 7807 problem+json (`title`/`detail`/`status`), and non-JSON bodies.
 */
export async function parseProblem(res: Pick<Response, "status" | "statusText" | "json" | "text" | "headers">): Promise<ApiError> {
  const fallback = new ApiError(res.status, DEFAULT_CODES[res.status] ?? "unavailable", res.statusText || `Request failed with status ${res.status}`);
  const contentType = typeof res.headers?.get === "function" ? (res.headers.get("content-type") ?? "") : "";
  if (!contentType.includes("json")) {
    return fallback;
  }
  let body: unknown;
  try {
    body = await res.json();
  } catch {
    return fallback;
  }
  if (!isRecord(body)) return fallback;

  // API Problem schema: { code, message, request_id, field_errors }
  if (typeof body.code === "string" && typeof body.message === "string") {
    const fieldErrors = Array.isArray(body.field_errors)
      ? body.field_errors
          .filter(isRecord)
          .map((f) => ({ field: typeof f.field === "string" ? f.field : "", message: typeof f.message === "string" ? f.message : "" }))
      : [];
    return new ApiError(res.status, body.code, body.message, typeof body.request_id === "string" ? body.request_id : null, fieldErrors);
  }

  // RFC 7807 problem+json: { type, title, status, detail }
  if (typeof body.title === "string" || typeof body.detail === "string") {
    const status = typeof body.status === "number" ? body.status : res.status;
    const message = typeof body.detail === "string" ? body.detail : (body.title as string);
    return new ApiError(status, DEFAULT_CODES[status] ?? "unavailable", message);
  }

  return fallback;
}

export type ApiFetchOptions = {
  token: string;
  method?: "GET" | "POST" | "PATCH" | "DELETE";
  body?: unknown;
  idempotencyKey?: string;
  baseUrl?: string;
  fetchImpl?: typeof fetch;
};

/** Call the API with a Bearer token and unwrap the success envelope. Throws {@link ApiError}. */
export async function apiFetch<T>(path: string, opts: ApiFetchOptions): Promise<Envelope<T>> {
  const doFetch = opts.fetchImpl ?? fetch;
  const res = await doFetch(`${opts.baseUrl ?? API_URL}${path}`, {
    method: opts.method ?? "GET",
    cache: "no-store",
    headers: {
      authorization: `Bearer ${opts.token}`,
      accept: "application/json",
      ...(opts.body !== undefined ? { "content-type": "application/json" } : {}),
      ...(opts.idempotencyKey ? { "idempotency-key": opts.idempotencyKey } : {}),
    },
    ...(opts.body !== undefined ? { body: JSON.stringify(opts.body) } : {}),
  });
  if (!res.ok) throw await parseProblem(res);

  let payload: unknown;
  try {
    payload = await res.json();
  } catch {
    throw new ApiError(res.status, "unavailable", "The API returned an unreadable response.");
  }
  if (!isRecord(payload) || !("data" in payload)) {
    throw new ApiError(res.status, "unavailable", "The API returned a malformed response envelope.");
  }
  return {
    data: payload.data as T,
    version: typeof payload.version === "number" ? payload.version : 0,
    requestId: typeof payload.request_id === "string" ? payload.request_id : "",
  };
}

/** Build the POST /v1/privacy/consents body for a purpose toggle. */
export function consentPayload(purpose: ConsentPurpose, granted: boolean): { purpose: ConsentPurpose; granted: boolean; policy_version: string } {
  return { purpose, granted, policy_version: PRIVACY_POLICY_VERSION };
}

/** Exact confirmation text the deletion gate requires (contract: `confirm: "DELETE"`). */
export const DELETION_CONFIRMATION = "DELETE";

/** Gate for the delete-account confirmation input. Case-sensitive, surrounding whitespace tolerated. */
export function deletionConfirmed(input: string): boolean {
  return input.trim() === DELETION_CONFIRMATION;
}

export function listConsents(token: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<ConsentState[]>("/v1/privacy/consents", { ...opts, token });
}

export function recordConsent(token: string, purpose: ConsentPurpose, granted: boolean, idempotencyKey: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<ConsentState>("/v1/privacy/consents", {
    ...opts,
    token,
    method: "POST",
    body: consentPayload(purpose, granted),
    idempotencyKey,
  });
}

export function fetchExport(token: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<DataExport>("/v1/privacy/export", { ...opts, token });
}

export function requestDeletion(token: string, idempotencyKey: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<DeletionStatus>("/v1/privacy/deletions", {
    ...opts,
    token,
    method: "POST",
    body: { confirm: DELETION_CONFIRMATION },
    idempotencyKey,
  });
}

export function getEntitlement(token: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<Entitlement>("/v1/me/entitlement", { ...opts, token });
}
