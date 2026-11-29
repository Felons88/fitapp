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
  method?: "GET" | "POST" | "PUT" | "PATCH" | "DELETE";
  body?: unknown;
  idempotencyKey?: string;
  /**
   * Optimistic-concurrency guard for versioned resources (ADR-0001). Sent as a
   * quoted integer — `If-Match: "3"` — matching the API's IfMatchHeader regex.
   */
  ifMatch?: number;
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
      ...(opts.ifMatch !== undefined ? { "if-match": `"${opts.ifMatch}"` } : {}),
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

// ---- Notifications (F44 smart notifications; mirrors contracts/src/notifications.ts) ----

/** Mirrors `NotificationCategory` in packages/contracts/src/notifications.ts. */
export const NOTIFICATION_CATEGORIES = [
  "workout_reminders",
  "recovery_reminders",
  "hydration_reminders",
  "weekly_report",
  "prs",
  "achievements",
  "challenge_updates",
  "friend_activity",
  "security",
] as const;
export type NotificationCategory = (typeof NOTIFICATION_CATEGORIES)[number];

export type NotificationCategories = Record<NotificationCategory, boolean>;

export type QuietHours = { start: string; end: string };

/** PUT body: full replace of the preference row. `version` is not part of the body. */
export type NotificationPreferencesPut = {
  categories: NotificationCategories;
  quiet_hours: QuietHours | null;
  timezone: string;
  push_enabled: boolean;
};

export type NotificationPreferences = NotificationPreferencesPut & { version: number };

/** Mirrors `NotificationStatus` in the contracts package. */
export const NOTIFICATION_STATUSES = ["pending", "sent", "failed", "skipped_pref", "skipped_quiet"] as const;
export type NotificationStatus = (typeof NOTIFICATION_STATUSES)[number];

export type ScheduledNotification = {
  id: string;
  owner_id: string;
  category: NotificationCategory;
  send_at: string;
  title: string;
  body: string;
  data: Record<string, unknown>;
  status: NotificationStatus;
  dedupe_key: string | null;
  version: number;
};

export type NotificationSend = {
  id: string;
  scheduled_id: string | null;
  provider: string;
  provider_id: string | null;
  sent_at: string | null;
  outcome: "delivered" | "sent" | "failed";
};

/** GET /v1/notifications response: recent scheduled rows plus the send log. */
export type NotificationFeed = { scheduled: ScheduledNotification[]; sends: NotificationSend[] };

export type DevicePlatform = "fcm" | "apns" | "web";

export type DeviceToken = {
  id: string;
  owner_id: string;
  platform: DevicePlatform;
  token: string;
  registered_at: string | null;
  revoked_at: string | null;
  version: number;
};

const HHMM = /^([01]\d|2[0-3]):[0-5]\d$/;

/**
 * Validates client-controlled notification preference input against the
 * NotificationPreferencesPut contract (all 9 category keys required, HH:MM
 * quiet hours, IANA timezone 1–64 chars, boolean push flag). Omitted
 * `quiet_hours`/`timezone`/`push_enabled` fall back to the API defaults.
 */
export function parseNotificationPreferencesPut(
  raw: unknown,
): { ok: true; value: NotificationPreferencesPut } | { ok: false; message: string } {
  const r = (typeof raw === "object" && raw !== null ? raw : {}) as Record<string, unknown>;

  const cats = (typeof r.categories === "object" && r.categories !== null ? r.categories : {}) as Record<string, unknown>;
  const categories = {} as NotificationCategories;
  for (const key of NOTIFICATION_CATEGORIES) {
    const v = cats[key];
    if (typeof v !== "boolean") {
      return { ok: false, message: `Missing or invalid category flag: ${key}.` };
    }
    categories[key] = v;
  }

  let quietHours: QuietHours | null = null;
  if (r.quiet_hours !== undefined && r.quiet_hours !== null) {
    const q = r.quiet_hours as Record<string, unknown>;
    const start = typeof q?.start === "string" ? q.start : "";
    const end = typeof q?.end === "string" ? q.end : "";
    if (!HHMM.test(start) || !HHMM.test(end)) {
      return { ok: false, message: "Quiet hours must use HH:MM 24-hour times." };
    }
    quietHours = { start, end };
  }

  const timezone = typeof r.timezone === "string" ? r.timezone.trim() : "UTC";
  if (timezone.length < 1 || timezone.length > 64) {
    return { ok: false, message: "Timezone must be 1–64 characters." };
  }
  try {
    new Intl.DateTimeFormat("en", { timeZone: timezone });
  } catch {
    return { ok: false, message: "Timezone must be a valid IANA name (e.g. America/Toronto)." };
  }

  const pushEnabled = r.push_enabled === undefined ? true : r.push_enabled;
  if (typeof pushEnabled !== "boolean") {
    return { ok: false, message: "push_enabled must be a boolean." };
  }

  return { ok: true, value: { categories, quiet_hours: quietHours, timezone, push_enabled: pushEnabled } };
}

export function getNotificationPreferences(token: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<NotificationPreferences>("/v1/notifications/preferences", { ...opts, token });
}

/**
 * PUT /v1/notifications/preferences — full replace guarded by If-Match.
 * `ifMatchVersion` is the row version last read; `0` creates the row.
 * A stale version makes the API return 409 conflict.
 */
export function putNotificationPreferences(
  token: string,
  prefs: NotificationPreferencesPut,
  ifMatchVersion: number,
  opts: Partial<ApiFetchOptions> = {},
) {
  return apiFetch<NotificationPreferences>("/v1/notifications/preferences", {
    ...opts,
    token,
    method: "PUT",
    body: prefs,
    ifMatch: ifMatchVersion,
  });
}

export function registerNotificationDevice(token: string, deviceToken: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<DeviceToken>("/v1/notifications/devices", {
    ...opts,
    token,
    method: "POST",
    body: { platform: "web" as DevicePlatform, token: deviceToken },
  });
}

export function revokeNotificationDevice(token: string, deviceToken: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<DeviceToken>(`/v1/notifications/devices/${encodeURIComponent(deviceToken)}`, { ...opts, token, method: "DELETE" });
}

export function getNotificationFeed(token: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<NotificationFeed>("/v1/notifications", { ...opts, token });
}

// ---- Administration center (F50; mirrors contracts/src/admin.ts) ----

/** Mirrors `AppRole` in packages/contracts/src/admin.ts. */
export const APP_ROLES = ["member", "trainer", "admin", "support"] as const;
export type AppRole = (typeof APP_ROLES)[number];

export function isAppRole(value: unknown): value is AppRole {
  return typeof value === "string" && (APP_ROLES as readonly string[]).includes(value);
}

/** Mirrors `AdminUser` — operational fields only (the API never returns photos, measurements or food data). */
export type AdminUser = {
  id: string;
  email: string;
  created_at: string;
  tier: string;
};

/** Mirrors `AdminUserList` — the envelope `data` of GET /v1/admin/users. */
export type AdminUserList = {
  users: AdminUser[];
  total: number;
  page: number;
  page_size: number;
};

/** Mirrors `AdminUserDetail` — the envelope `data` of GET /v1/admin/users/:id. */
export type AdminUserDetail = {
  id: string;
  email: string;
  created_at: string;
  roles: AppRole[];
  profile: { display_name: string | null; unit_system: string } | null;
  entitlement: { tier: string; source: string; expires_at: string | null } | null;
  deletion: { status: string; requested_at: string; completed_at: string | null } | null;
};

/** Mirrors `AdminAuditEntry` — one row of GET /v1/admin/audit-log (a bare array, newest first). */
export type AdminAuditEntry = {
  id: number;
  actor_id: string | null;
  action: string;
  target: string | null;
  detail: Record<string, unknown>;
  created_at: string;
};

/** Mirrors `AdminDeletion` — one row of GET /v1/admin/deletions (a bare array, newest first). */
export type AdminDeletion = {
  id: string;
  owner_id: string;
  status: string;
  requested_at: string;
  completed_at: string | null;
};

/** Mirrors `AdminStats` — live counts, never projections or estimates. */
export type AdminStats = {
  users_total: number;
  users_by_tier: Record<string, number>;
  workouts_last_30d: number;
};

/** Mirrors `AdminRoleResult` — the envelope `data` of POST /v1/admin/users/:id/role. */
export type AdminRoleResult = {
  user_id: string;
  roles: AppRole[];
};

/** Fixed page size for the admin user table (the API allows 1–100). */
export const ADMIN_USERS_PAGE_SIZE = 25;

/** Rows rendered per audit-log page; the API accepts `limit` 1–200 and returns the newest rows. */
export const ADMIN_AUDIT_PAGE_SIZE = 50;
export const ADMIN_AUDIT_MAX_LIMIT = 200;

/**
 * Normalizes a `?page=` search param into a 1-based integer page.
 * Non-numeric, fractional and non-positive input all fall back to page 1.
 */
export function parseAdminPage(raw: string | string[] | undefined): number {
  const s = Array.isArray(raw) ? raw[0] : raw;
  const n = typeof s === "string" ? Number(s) : NaN;
  return Number.isInteger(n) && n >= 1 ? n : 1;
}

/**
 * The audit endpoint only takes `limit` (capped at 200) and returns the newest
 * rows, so page N fetches `N * page_size` rows and renders the last slice.
 * `limit` is capped at ADMIN_AUDIT_MAX_LIMIT, which bounds the reachable pages.
 */
export function auditWindowForPage(page: number): { limit: number; offset: number } {
  const p = Number.isInteger(page) && page >= 1 ? page : 1;
  return { limit: Math.min(p * ADMIN_AUDIT_PAGE_SIZE, ADMIN_AUDIT_MAX_LIMIT), offset: (p - 1) * ADMIN_AUDIT_PAGE_SIZE };
}

/** True when an ApiError means the caller is not an authorized admin (missing/expired token or no admin role). */
export function isAdminAccessDenied(e: unknown): e is ApiError {
  return e instanceof ApiError && (e.status === 401 || e.status === 403);
}

export function getAdminStats(token: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<AdminStats>("/v1/admin/stats", { ...opts, token });
}

export function listAdminUsers(token: string, page: number, opts: Partial<ApiFetchOptions> = {}) {
  const p = Number.isInteger(page) && page >= 1 ? page : 1;
  return apiFetch<AdminUserList>(`/v1/admin/users?page=${p}&page_size=${ADMIN_USERS_PAGE_SIZE}`, { ...opts, token });
}

export function getAdminUser(token: string, userId: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<AdminUserDetail>(`/v1/admin/users/${encodeURIComponent(userId)}`, { ...opts, token });
}

export function listAdminAuditLog(token: string, limit: number, opts: Partial<ApiFetchOptions> = {}) {
  const l = Number.isInteger(limit) ? Math.min(Math.max(limit, 1), ADMIN_AUDIT_MAX_LIMIT) : ADMIN_AUDIT_PAGE_SIZE;
  return apiFetch<AdminAuditEntry[]>(`/v1/admin/audit-log?limit=${l}`, { ...opts, token });
}

export function listAdminDeletions(token: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<AdminDeletion[]>("/v1/admin/deletions", { ...opts, token });
}

/**
 * POST /v1/admin/users/:id/role — grants `role` ('member' revokes all roles).
 * The API requires a recent sign-in (401 `unauthenticated` when stale) and
 * refuses to demote the last admin (409 `conflict`). Audited server-side.
 */
export function setAdminUserRole(token: string, userId: string, role: AppRole, idempotencyKey: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<AdminRoleResult>(`/v1/admin/users/${encodeURIComponent(userId)}/role`, {
    ...opts,
    token,
    method: "POST",
    body: { role },
    idempotencyKey,
  });
}

// ---- Personal trainer portal (F49; mirrors contracts/src/admin.ts) ----

/** Mirrors `TrainerLinkStatus` in packages/contracts/src/admin.ts. */
export const TRAINER_LINK_STATUSES = ["pending", "active", "ended"] as const;
export type TrainerLinkStatus = (typeof TRAINER_LINK_STATUSES)[number];

export function isTrainerLinkStatus(value: unknown): value is TrainerLinkStatus {
  return typeof value === "string" && (TRAINER_LINK_STATUSES as readonly string[]).includes(value);
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Client-side check matching the API's `Uuid` schema (canonical 8-4-4-4-12 form). */
export function isUuid(value: unknown): value is string {
  return typeof value === "string" && UUID_RE.test(value);
}

/** Mirrors `TrainerLink` — one row of the trainer_clients delegation table. */
export type TrainerLink = {
  id: string;
  trainer_id: string;
  client_id: string;
  status: TrainerLinkStatus;
  /** Client-controlled consent flag: false ⇒ aggregate counts only, true ⇒ also per-session detail. Never photos/measurements. */
  share_details: boolean;
  created_at: string;
  version: number;
};

/** Mirrors `ClientTrainerView` — the envelope `data` of GET /v1/me/trainer. */
export type ClientTrainerView = {
  incoming: TrainerLink[];
  active: TrainerLink[];
  ended: TrainerLink[];
};

/** One entry of `TrainerClientSummary.recent_sessions` — populated only when the client enabled share_details. */
export type TrainerClientSession = {
  id: string;
  title: string;
  status: string;
  started_at: string;
  ended_at: string | null;
};

/**
 * Mirrors `TrainerClientSummary` — the envelope `data` of GET /v1/trainer/clients/:id/summary.
 * Aggregate counts only unless share_details is on; progress photos and body
 * measurements have no access path and are never part of this shape.
 */
export type TrainerClientSummary = {
  client_id: string;
  share_details: boolean;
  workouts_30d: number;
  last_active_at: string | null;
  current_streak_days: number;
  recent_sessions: TrainerClientSession[];
};

/**
 * True when an ApiError means the caller can't use the trainer portal: 401 for a
 * missing/expired session, 403 for an account without the trainer role (or a link
 * outside the caller's scope) and 404 for a link that doesn't exist.
 */
export function isTrainerAccessDenied(e: unknown): e is ApiError {
  return e instanceof ApiError && (e.status === 401 || e.status === 403 || e.status === 404);
}

/**
 * POST /v1/trainer/clients/invite — creates a pending link (trainer role required;
 * the invited client accepts it from their own account). `linkId` is the
 * client-generated pair id and `idempotencyKey` the operation id — together they
 * make retries safe: the API replays the stored response instead of inserting twice.
 * The API returns 409 when a pending/active link with that client already exists
 * and 422 when the id is the caller's own.
 */
export function inviteTrainerClient(
  token: string,
  clientId: string,
  linkId: string,
  idempotencyKey: string,
  opts: Partial<ApiFetchOptions> = {},
) {
  return apiFetch<TrainerLink>("/v1/trainer/clients/invite", {
    ...opts,
    token,
    method: "POST",
    body: { id: linkId, client_id: clientId },
    idempotencyKey,
  });
}

/** GET /v1/trainer/clients — every link for the caller (pending, active and ended), oldest first. Trainer role required. */
export function listTrainerClients(token: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<TrainerLink[]>("/v1/trainer/clients", { ...opts, token });
}

/**
 * GET /v1/trainer/clients/:id/summary — aggregate activity for an active link.
 * `recent_sessions` is empty unless the client enabled share_details.
 * The API returns 403/404 when the link isn't an active link owned by the caller.
 */
export function getTrainerClientSummary(token: string, linkId: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<TrainerClientSummary>(`/v1/trainer/clients/${encodeURIComponent(linkId)}/summary`, { ...opts, token });
}

/** POST /v1/trainer/clients/:id/end — trainer-side cancel of a pending invite or end of an active link. */
export function endTrainerClientLink(token: string, linkId: string, idempotencyKey: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<TrainerLink>(`/v1/trainer/clients/${encodeURIComponent(linkId)}/end`, {
    ...opts,
    token,
    method: "POST",
    idempotencyKey,
  });
}

/** GET /v1/me/trainer — the client's own view of trainer links: pending invites, active links and history. */
export function getMyTrainerLinks(token: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<ClientTrainerView>("/v1/me/trainer", { ...opts, token });
}

/**
 * POST /v1/me/trainer/accept — accepts a pending invite (body keys omitted when undefined).
 * `shareDetails` is the client's consent for per-session workout detail —
 * it never covers progress photos or body measurements.
 */
export function acceptMyTrainerLink(
  token: string,
  args: { linkId?: string; shareDetails?: boolean },
  idempotencyKey: string,
  opts: Partial<ApiFetchOptions> = {},
) {
  const body: { link_id?: string; share_details?: boolean } = {};
  if (args.linkId !== undefined) body.link_id = args.linkId;
  if (args.shareDetails !== undefined) body.share_details = args.shareDetails;
  return apiFetch<TrainerLink>("/v1/me/trainer/accept", { ...opts, token, method: "POST", body, idempotencyKey });
}

/** POST /v1/me/trainer/end — the client ends an active link (or declines a pending invite). */
export function endMyTrainerLink(token: string, linkId: string, idempotencyKey: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<TrainerLink>("/v1/me/trainer/end", {
    ...opts,
    token,
    method: "POST",
    body: { link_id: linkId },
    idempotencyKey,
  });
}
