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

// ---- Exercise catalog (F13; mirrors contracts/src/catalog.ts) ----

/** Mirrors `Exercise` — published catalog rows; the same read policy applies to every caller. */
export type ExerciseSummary = {
  id: string;
  slug: string;
  name: string;
  pattern: string;
  equipment: string[];
  difficulty: "beginner" | "intermediate" | "advanced";
  instructions: string;
  camera_tracking_status: "unsupported" | "research" | "validated";
  muscles: { muscle: string; role: "primary" | "secondary" }[];
};

/** The catalog endpoint accepts limit 1–100 (contract `ExerciseQuery`). */
export const EXERCISES_PAGE_LIMIT = 100;

/** GET /v1/exercises — the published exercise catalog, name-sorted. Used to label analytics selectors. */
export function listExercises(token: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<ExerciseSummary[]>(`/v1/exercises?limit=${EXERCISES_PAGE_LIMIT}`, { ...opts, token });
}

// ---- Weekly reports (F29; mirrors contracts/src/reports.ts + routes-reports.ts) ----

/** Mirrors `ReportSource`: 'deterministic' reports have metrics only — `narrative` stays null. */
export const REPORT_SOURCES = ["deterministic", "ai_assisted"] as const;
export type ReportSource = (typeof REPORT_SOURCES)[number];

/** Mirrors `TopExercise` — one row of `WeeklyMetrics.top_exercises`. */
export type TopExercise = {
  exercise_id: string;
  name: string;
  sets: number;
  reps: number;
  volume_kg: number;
};

/** Mirrors `WeeklyMetrics` — every field is a real aggregation over the caller's logged sets. */
export type WeeklyMetrics = {
  week_start: string;
  workouts: number;
  sets: number;
  reps: number;
  volume_kg: number;
  streak_weeks: number;
  pr_count: number;
  top_exercises: TopExercise[];
};

/**
 * Mirrors `WeeklyReport`. `narrative` is null until an AI-assisted pipeline
 * writes one — clients render metrics-only and say so rather than fabricating text.
 */
export type WeeklyReport = {
  id: string;
  owner_id: string;
  /** ISO week Monday, YYYY-MM-DD. */
  week_start: string;
  metrics: WeeklyMetrics;
  narrative: string | null;
  source: ReportSource;
  generated_at: string;
  version: number;
};

/** Default page size for the report list; the API accepts limit 1–50. */
export const WEEKLY_REPORTS_PAGE_SIZE = 20;
export const WEEKLY_REPORTS_MAX_LIMIT = 50;

/** GET /v1/reports/weekly — the caller's reports, newest week first. */
export function listWeeklyReports(
  token: string,
  args: { limit?: number; offset?: number } = {},
  opts: Partial<ApiFetchOptions> = {},
) {
  const limit = Number.isInteger(args.limit) ? Math.min(Math.max(args.limit as number, 1), WEEKLY_REPORTS_MAX_LIMIT) : WEEKLY_REPORTS_PAGE_SIZE;
  const offset = Number.isInteger(args.offset) && (args.offset as number) >= 0 ? (args.offset as number) : 0;
  return apiFetch<WeeklyReport[]>(`/v1/reports/weekly?limit=${limit}&offset=${offset}`, { ...opts, token });
}

/**
 * GET /v1/reports/weekly/:weekStart — a single report. The API normalizes the
 * param to its ISO week Monday, so any date inside the week resolves the same row.
 */
export function getWeeklyReport(token: string, weekStart: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<WeeklyReport>(`/v1/reports/weekly/${encodeURIComponent(weekStart)}`, { ...opts, token });
}

/**
 * POST /v1/reports/weekly/generate — deterministic generation for the last
 * completed ISO week (or `weekStart` for a specific completed week). No AI
 * credentials exist in this environment, so `narrative` stays null rather than
 * fabricating text.
 */
export function generateWeeklyReport(token: string, weekStart: string | undefined, idempotencyKey: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<WeeklyReport>("/v1/reports/weekly/generate", {
    ...opts,
    token,
    method: "POST",
    body: weekStart === undefined ? {} : { week_start: weekStart },
    idempotencyKey,
  });
}

// ---- Private journal (F45; mirrors routes-journal.ts) ----

/** Mirrors the `entry_kind` enum on the journal create contract. */
export const JOURNAL_ENTRY_KINDS = ["written", "dictated"] as const;
export type JournalEntryKind = (typeof JOURNAL_ENTRY_KINDS)[number];

export function isJournalEntryKind(value: unknown): value is JournalEntryKind {
  return typeof value === "string" && (JOURNAL_ENTRY_KINDS as readonly string[]).includes(value);
}

/**
 * Mirrors the journal rowOut projection. `ai_summary` stays null until a
 * consented summarizer exists — the sandbox path stamps
 * `ai_summary_source: 'sandbox'`, never 'ai_assisted'.
 */
export type JournalEntry = {
  id: string;
  local_date: string;
  body: string;
  entry_kind: JournalEntryKind;
  ai_summary: string | null;
  ai_summary_source: string | null;
  created_at: string;
  updated_at: string;
  version: number;
};

/** Envelope `data` of GET /v1/journal. */
export type JournalList = { entries: JournalEntry[] };

/** Journal list defaults: the API defaults limit to 50 and caps it at 200. */
export const JOURNAL_PAGE_SIZE = 50;
export const JOURNAL_MAX_LIMIT = 200;
export const JOURNAL_BODY_MAX = 10_000;

const DATE_ONLY_RE = /^\d{4}-\d{2}-\d{2}$/;
const MONTH_RE = /^\d{4}-\d{2}$/;

/**
 * Strict YYYY-MM-DD check: unlike `Date.parse`, this rejects rolled-over
 * dates like 2026-02-31. Matches the journal/calendar DateOnly fields.
 */
export function isDateOnly(value: unknown): value is string {
  if (typeof value !== "string" || !DATE_ONLY_RE.test(value)) return false;
  const [y, m, d] = value.split("-").map(Number) as [number, number, number];
  const dt = new Date(Date.UTC(y, m - 1, d));
  return dt.getUTCFullYear() === y && dt.getUTCMonth() === m - 1 && dt.getUTCDate() === d;
}

/** Validates a journal body against the create/patch contract (1–10,000 chars, trimmed). */
export function parseJournalBody(raw: unknown): { ok: true; value: string } | { ok: false; message: string } {
  const body = typeof raw === "string" ? raw.trim() : "";
  if (body.length < 1 || body.length > JOURNAL_BODY_MAX) {
    return { ok: false, message: `Entry text must be 1–${JOURNAL_BODY_MAX.toLocaleString()} characters.` };
  }
  return { ok: true, value: body };
}

export type JournalEntryInput = { local_date: string; body: string; entry_kind: JournalEntryKind };

/**
 * Validates client-controlled journal create input against the CreateEntry
 * contract (local_date YYYY-MM-DD, body 1–10,000, entry_kind written|dictated).
 * `entry_kind` defaults to 'written' like the API schema.
 */
export function parseJournalEntryInput(raw: unknown): { ok: true; value: JournalEntryInput } | { ok: false; message: string } {
  const r = (typeof raw === "object" && raw !== null ? raw : {}) as Record<string, unknown>;
  if (!isDateOnly(r.local_date)) {
    return { ok: false, message: "Entry date must be a valid calendar date (YYYY-MM-DD)." };
  }
  const body = parseJournalBody(r.body);
  if (!body.ok) return body;
  const kind = r.entry_kind === undefined ? "written" : r.entry_kind;
  if (!isJournalEntryKind(kind)) {
    return { ok: false, message: "Entry kind must be 'written' or 'dictated'." };
  }
  return { ok: true, value: { local_date: r.local_date, body: body.value, entry_kind: kind } };
}

/** GET /v1/journal — the caller's entries, newest local_date first. */
export function listJournalEntries(
  token: string,
  args: { limit?: number; offset?: number } = {},
  opts: Partial<ApiFetchOptions> = {},
) {
  const limit = Number.isInteger(args.limit) ? Math.min(Math.max(args.limit as number, 1), JOURNAL_MAX_LIMIT) : JOURNAL_PAGE_SIZE;
  const offset = Number.isInteger(args.offset) && (args.offset as number) >= 0 ? (args.offset as number) : 0;
  return apiFetch<JournalList>(`/v1/journal?limit=${limit}&offset=${offset}`, { ...opts, token });
}

/**
 * POST /v1/journal — creates a private entry. `entry.id` is the client-generated
 * row id and `idempotencyKey` the operation id: a retry replays the stored
 * response instead of inserting twice.
 */
export function createJournalEntry(token: string, entry: { id: string } & JournalEntryInput, idempotencyKey: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<JournalEntry>("/v1/journal", {
    ...opts,
    token,
    method: "POST",
    body: { id: entry.id, local_date: entry.local_date, body: entry.body, entry_kind: entry.entry_kind },
    idempotencyKey,
  });
}

/**
 * PATCH /v1/journal/:id — replaces the entry body, guarded by If-Match
 * (`"N"`, the row version last read). A stale version returns 409 `conflict`.
 */
export function updateJournalEntry(token: string, entryId: string, body: string, ifMatchVersion: number, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<JournalEntry>(`/v1/journal/${encodeURIComponent(entryId)}`, {
    ...opts,
    token,
    method: "PATCH",
    body: { body },
    ifMatch: ifMatchVersion,
  });
}

/** DELETE /v1/journal/:id — removes the entry, guarded by If-Match. */
export function deleteJournalEntry(token: string, entryId: string, ifMatchVersion: number, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<{ id: string; deleted: true }>(`/v1/journal/${encodeURIComponent(entryId)}`, {
    ...opts,
    token,
    method: "DELETE",
    ifMatch: ifMatchVersion,
  });
}

// ---- Workout calendar (F18; mirrors contracts/src/calendar.ts + routes-calendar.ts) ----

/** Mirrors `ScheduledStatus`. Only 'planned' entries accept changes — the rest are immutable server-side. */
export const SCHEDULED_STATUSES = ["planned", "completed", "skipped", "rescheduled"] as const;
export type ScheduledStatus = (typeof SCHEDULED_STATUSES)[number];

/** Mirrors `ScheduledTransition` — the only transitions allowed out of 'planned'. */
export const SCHEDULED_TRANSITIONS = ["completed", "skipped", "rescheduled"] as const;
export type ScheduledTransition = (typeof SCHEDULED_TRANSITIONS)[number];

export function isScheduledStatus(value: unknown): value is ScheduledStatus {
  return typeof value === "string" && (SCHEDULED_STATUSES as readonly string[]).includes(value);
}

/** Mirrors `ScheduledSession`. */
export type ScheduledSession = {
  id: string;
  owner_id: string;
  plan_id: string | null;
  workout_session_id: string | null;
  local_date: string;
  title: string;
  status: ScheduledStatus;
  reminder_minutes_before: number | null;
  version: number;
};

/** Mirrors the workout projection inside `CalendarMonth` (routes-calendar.ts workoutOut). */
export type CalendarWorkout = {
  id: string;
  owner_id: string;
  title: string;
  status: string;
  started_at: string;
  ended_at: string | null;
  version: number;
};

/** Mirrors `CalendarMonth` — the envelope `data` of GET /v1/calendar?month=YYYY-MM. */
export type CalendarMonth = {
  month: string;
  scheduled: ScheduledSession[];
  workouts: CalendarWorkout[];
};

/** Body shape of PATCH /v1/calendar/:id (contract `PatchScheduledSession`; at least one field). */
export type ScheduledSessionPatch = {
  title?: string;
  local_date?: string;
  reminder_minutes_before?: number | null;
  status?: ScheduledTransition;
  workout_session_id?: string;
};

/** True for a real YYYY-MM month (months 01–12). */
export function isCalendarMonth(value: unknown): value is string {
  if (typeof value !== "string" || !MONTH_RE.test(value)) return false;
  const m = Number(value.slice(5));
  return m >= 1 && m <= 12;
}

/**
 * Normalizes a `?month=` search param to YYYY-MM. Arrays take the first value;
 * anything malformed returns null so the caller can fall back to the current month.
 */
export function parseCalendarMonth(raw: string | string[] | undefined): string | null {
  const s = Array.isArray(raw) ? raw[0] : raw;
  return isCalendarMonth(s) ? s : null;
}

/** Shifts a YYYY-MM month by `delta` months (negative = earlier). Caller passes a validated month. */
export function shiftCalendarMonth(month: string, delta: number): string {
  const [y, m] = month.split("-").map(Number) as [number, number];
  const dt = new Date(Date.UTC(y, m - 1 + delta, 1));
  return `${dt.getUTCFullYear()}-${String(dt.getUTCMonth() + 1).padStart(2, "0")}`;
}

export type ScheduleSessionInput = { local_date: string; title: string };

/** Validates schedule-form input against `ScheduleSession` (title 1–120 trimmed, local_date strict). */
export function parseScheduleInput(raw: unknown): { ok: true; value: ScheduleSessionInput } | { ok: false; message: string } {
  const r = (typeof raw === "object" && raw !== null ? raw : {}) as Record<string, unknown>;
  const title = typeof r.title === "string" ? r.title.trim() : "";
  if (title.length < 1 || title.length > 120) {
    return { ok: false, message: "Title must be 1–120 characters." };
  }
  if (!isDateOnly(r.local_date)) {
    return { ok: false, message: "Pick a valid calendar date." };
  }
  return { ok: true, value: { local_date: r.local_date, title } };
}

/** GET /v1/calendar?month=YYYY-MM — planned entries plus real workouts for one month window. */
export function getCalendarMonth(token: string, month: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<CalendarMonth>(`/v1/calendar?month=${encodeURIComponent(month)}`, { ...opts, token });
}

/**
 * POST /v1/calendar/schedule — creates a 'planned' entry. `session.id` is the
 * client-generated row id and `idempotencyKey` the operation id, so a retry
 * replays the stored response instead of scheduling twice.
 */
export function scheduleCalendarSession(token: string, session: { id: string } & ScheduleSessionInput, idempotencyKey: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<ScheduledSession>("/v1/calendar/schedule", {
    ...opts,
    token,
    method: "POST",
    body: { id: session.id, local_date: session.local_date, title: session.title },
    idempotencyKey,
  });
}

/**
 * PATCH /v1/calendar/:id — transitions or edits a 'planned' entry, guarded by
 * If-Match. The API rejects changes to non-planned entries with 409 `conflict`
 * and requires `local_date` for 'rescheduled' / `workout_session_id` for 'completed'.
 */
export function patchCalendarSession(token: string, sessionId: string, patch: ScheduledSessionPatch, ifMatchVersion: number, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<ScheduledSession>(`/v1/calendar/${encodeURIComponent(sessionId)}`, {
    ...opts,
    token,
    method: "PATCH",
    body: patch,
    ifMatch: ifMatchVersion,
  });
}

/** DELETE /v1/calendar/:id — removes a 'planned' entry, guarded by If-Match. */
export function deleteCalendarSession(token: string, sessionId: string, ifMatchVersion: number, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<{ id: string; deleted: true }>(`/v1/calendar/${encodeURIComponent(sessionId)}`, {
    ...opts,
    token,
    method: "DELETE",
    ifMatch: ifMatchVersion,
  });
}

// ---- Analytics (F23/F24; mirrors routes-insights.ts → domain analytics.ts) ----

/** Mirrors `ProgressPoint` — best-set e1RM for one session date. `e1rm` is an Epley estimate, not a measured max. */
export type ProgressPoint = {
  date: string;
  e1rm: number;
  bestWeightKg: number;
  reps: number;
};

/** Envelope `data` of GET /v1/analytics/progression. */
export type ProgressionResult = {
  exercise_id: string;
  points: ProgressPoint[];
  unit: "kg";
};

/** Mirrors `VolumeBucket` — one ISO week of kg-normalized volume for one exercise. */
export type VolumeBucket = {
  weekStart: string;
  exerciseId: string;
  sets: number;
  totalReps: number;
  volumeKg: number;
};

/** Envelope `data` of GET /v1/analytics/volume. */
export type VolumeResult = {
  weeks: VolumeBucket[];
  unit: "kg";
};

/** GET /v1/analytics/progression?exercise_id=uuid — per-exercise e1RM series from confirmed sets. */
export function getProgression(token: string, exerciseId: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<ProgressionResult>(`/v1/analytics/progression?exercise_id=${encodeURIComponent(exerciseId)}`, { ...opts, token });
}

/** GET /v1/analytics/volume — weekly volume buckets per exercise; `exerciseId` narrows to one exercise. */
export function getVolumeAnalytics(token: string, exerciseId?: string, opts: Partial<ApiFetchOptions> = {}) {
  const q = exerciseId ? `?exercise_id=${encodeURIComponent(exerciseId)}` : "";
  return apiFetch<VolumeResult>(`/v1/analytics/volume${q}`, { ...opts, token });
}

// ---- Program templates (F19; mirrors contracts/src/programs.ts + routes-programs.ts) ----

/** Mirrors `ProgramCareerArea`. */
export const PROGRAM_CAREER_AREAS = ["military", "firefighting", "law_enforcement", "general_tactical"] as const;
export type ProgramCareerArea = (typeof PROGRAM_CAREER_AREAS)[number];

/** Mirrors `ProgramLevel`. */
export const PROGRAM_LEVELS = ["beginner", "intermediate", "advanced"] as const;
export type ProgramLevel = (typeof PROGRAM_LEVELS)[number];

/** Mirrors `ProgramEnrollmentStatus`. */
export const PROGRAM_ENROLLMENT_STATUSES = ["active", "completed", "dropped"] as const;
export type ProgramEnrollmentStatus = (typeof PROGRAM_ENROLLMENT_STATUSES)[number];

/** Mirrors `ProgramTemplate`. `source_label` is null for general conditioning — never imply an official standard. */
export type ProgramTemplate = {
  id: string;
  slug: string;
  title: string;
  career_area: ProgramCareerArea;
  description: string;
  source_label: string | null;
  source_version: string | null;
  weeks: number;
  level: ProgramLevel;
  version: number;
};

/** Mirrors `ProgramExercise` inside a `ProgramDay`. */
export type ProgramDayExercise = { name: string; sets: number; reps: number; equipment: string };

/** Mirrors `ProgramDay` — one session inside a program week. */
export type ProgramDay = {
  id: string;
  week: number;
  day_index: number;
  title: string;
  exercises: ProgramDayExercise[];
};

/** Mirrors `ProgramDetail` — the envelope `data` of GET /v1/programs/:id. */
export type ProgramDetail = ProgramTemplate & { days: ProgramDay[] };

/** Mirrors `ProgramEnrollment` — the envelope `data` of enroll/complete/drop responses. */
export type ProgramEnrollment = {
  id: string;
  owner_id: string;
  template_id: string;
  plan_id: string | null;
  status: ProgramEnrollmentStatus;
  started_on: string;
  version: number;
};

/** GET /v1/programs — the published template catalog, ordered by career area then title. */
export function listProgramTemplates(token: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<ProgramTemplate[]>("/v1/programs", { ...opts, token });
}

/** GET /v1/programs/:id — one template plus its ordered program days. 404 for unknown/unpublished ids. */
export function getProgramTemplate(token: string, templateId: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<ProgramDetail>(`/v1/programs/${encodeURIComponent(templateId)}`, { ...opts, token });
}

/**
 * POST /v1/programs/:id/enroll — adopts a published template; the API creates a
 * plan + plan_days tree so the program appears in GET /v1/plans. `enrollmentId`
 * is the client-generated row id and `idempotencyKey` the operation id, so a
 * retry replays the stored response. The API returns 409 when an active
 * enrollment already exists for this template.
 */
export function enrollProgram(token: string, templateId: string, enrollmentId: string, idempotencyKey: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<ProgramEnrollment>(`/v1/programs/${encodeURIComponent(templateId)}/enroll`, {
    ...opts,
    token,
    method: "POST",
    body: { id: enrollmentId },
    idempotencyKey,
  });
}

/**
 * POST /v1/programs/enrollments/:id/{complete,drop} — terminal transitions on an
 * 'active' enrollment, optimistic-locked by If-Match (the enrollment version last
 * read). A stale version or non-active enrollment returns 409 `conflict`.
 */
export function transitionProgramEnrollment(
  token: string,
  enrollmentId: string,
  to: "completed" | "dropped",
  ifMatchVersion: number,
  idempotencyKey: string,
  opts: Partial<ApiFetchOptions> = {},
) {
  return apiFetch<ProgramEnrollment>(`/v1/programs/enrollments/${encodeURIComponent(enrollmentId)}/${to === "completed" ? "complete" : "drop"}`, {
    ...opts,
    token,
    method: "POST",
    ifMatch: ifMatchVersion,
    idempotencyKey,
  });
}

// ---- Exercise substitutions (F16; mirrors contracts/src/training.ts + routes-training.ts) ----

/** Mirrors `SubstituteReason`. */
export const SUBSTITUTE_REASONS = ["equipment", "injury", "preference"] as const;
export type SubstituteReason = (typeof SUBSTITUTE_REASONS)[number];

export function isSubstituteReason(value: unknown): value is SubstituteReason {
  return typeof value === "string" && (SUBSTITUTE_REASONS as readonly string[]).includes(value);
}

/** Mirrors `ExerciseSubstitute` — one published substitution rule for an exercise. */
export type ExerciseSubstitute = {
  id: string;
  exercise_id: string;
  name: string;
  reason_code: SubstituteReason;
  note: string | null;
  provisional: boolean;
};

/** Mirrors `PlanExerciseEntry` — the updated row after a swap. */
export type PlanExerciseEntry = {
  id: string;
  plan_day_id: string;
  exercise_id: string;
  position: number;
  target_sets: number;
  rep_min: number;
  rep_max: number;
  rest_seconds: number;
  version: number;
};

/** Mirrors `SubstitutionResult` — the envelope `data` of the substitute POST. */
export type SubstitutionResult = {
  entry: PlanExerciseEntry;
  substitution: {
    id: string;
    plan_exercise_id: string;
    from_exercise_id: string;
    to_exercise_id: string;
    reason_code: SubstituteReason;
    created_at: string;
  };
};

/** GET /v1/exercises/:id/substitutes — published rules for one exercise; `reason` narrows to one reason_code. */
export function listExerciseSubstitutes(token: string, exerciseId: string, reason?: SubstituteReason, opts: Partial<ApiFetchOptions> = {}) {
  const q = reason ? `?reason=${encodeURIComponent(reason)}` : "";
  return apiFetch<ExerciseSubstitute[]>(`/v1/exercises/${encodeURIComponent(exerciseId)}/substitutes${q}`, { ...opts, token });
}

/**
 * POST /v1/plans/:plan_id/exercises/:entry_id/substitute — swaps one plan entry
 * for an allowed substitute, guarded by If-Match on the PLAN version (the
 * aggregate bumped server-side). The API returns 409 `conflict` for a stale
 * plan version and 422 when no published rule covers the exercise pair.
 */
export function substitutePlanExercise(
  token: string,
  planId: string,
  entryId: string,
  toExerciseId: string,
  ifMatchVersion: number,
  idempotencyKey: string,
  reasonCode?: SubstituteReason,
  opts: Partial<ApiFetchOptions> = {},
) {
  const body: { to_exercise_id: string; reason_code?: SubstituteReason } = { to_exercise_id: toExerciseId };
  if (reasonCode !== undefined) body.reason_code = reasonCode;
  return apiFetch<SubstitutionResult>(
    `/v1/plans/${encodeURIComponent(planId)}/exercises/${encodeURIComponent(entryId)}/substitute`,
    { ...opts, token, method: "POST", body, ifMatch: ifMatchVersion, idempotencyKey },
  );
}

// ---- Recovery & readiness (F37/F38; mirrors domain recovery-map.ts/readiness.ts + routes-health.ts/routes-insights.ts) ----

/** Mirrors `MuscleGroup` in packages/domain/src/recovery-map.ts. */
export const MUSCLE_GROUPS = ["chest", "back", "shoulders", "biceps", "triceps", "quads", "hamstrings", "glutes", "calves", "core"] as const;
export type MuscleGroup = (typeof MUSCLE_GROUPS)[number];

/** Mirrors `MuscleStatus` — an estimated recovery state, not a measurement. */
export const MUSCLE_STATUSES = ["recovered", "recovering", "fatigued"] as const;
export type MuscleStatus = (typeof MUSCLE_STATUSES)[number];

/** Mirrors `MuscleEstimate` — one chip of the recovery map. */
export type MuscleEstimate = { muscle: MuscleGroup; status: MuscleStatus; score: number; basis: string };

/** Envelope `data` of GET /v1/recovery/map — estimates from the last 7 days of load plus the latest check-in. */
export type RecoveryMap = { muscles: MuscleEstimate[]; disclaimer: string };

/** Mirrors the recovery_checkins row returned by GET /v1/recovery/checkins/:date (404 when none exists for the date). */
export type RecoveryCheckin = {
  id: string;
  owner_id: string;
  local_date: string;
  sleep_hours: number | null;
  energy: number | null;
  soreness: number | null;
  pain_reported: boolean;
  version: number;
};

/** Mirrors `ReadinessOut` in contracts/src/nutrition.ts — `score`/`label` are absent when status is 'unknown'. */
export type ReadinessResult = {
  status: "unknown" | "scored";
  score?: number;
  label?: "low" | "moderate" | "high";
  confidence: number;
  missing: string[];
  stop_guidance: boolean;
  explanation: string;
  recorded_at: string;
};

/** Envelope `data` of POST /v1/recovery/checkins. */
export type CheckinResponse = { checkin_id: string; readiness: ReadinessResult };

export type CheckinInput = {
  local_date: string;
  sleep_hours: number | null;
  energy: number | null;
  soreness: number | null;
  pain_reported: boolean;
};

/**
 * Validates client-controlled check-in input against the `CheckIn` contract
 * (local_date YYYY-MM-DD; sleep_hours 0–24, energy/soreness ints 1–5 — each
 * optional; pain_reported boolean). Empty/omitted signals fall back to null:
 * the API scores what's present and reports the rest as missing.
 */
export function parseCheckinInput(raw: unknown): { ok: true; value: CheckinInput } | { ok: false; message: string } {
  const r = (typeof raw === "object" && raw !== null ? raw : {}) as Record<string, unknown>;
  if (!isDateOnly(r.local_date)) {
    return { ok: false, message: "Check-in date must be a valid calendar date (YYYY-MM-DD)." };
  }
  const opt = (v: unknown, name: string, integer: boolean, lo: number, hi: number): { ok: true; value: number | null } | { ok: false; message: string } => {
    if (v === undefined || v === null || v === "") return { ok: true, value: null };
    const n = Number(v);
    if (!Number.isFinite(n) || n < lo || n > hi || (integer && !Number.isInteger(n))) {
      return { ok: false, message: `${name} must be a ${integer ? "whole " : ""}number between ${lo} and ${hi}.` };
    }
    return { ok: true, value: n };
  };
  const sleep = opt(r.sleep_hours, "Sleep hours", false, 0, 24);
  if (!sleep.ok) return sleep;
  const energy = opt(r.energy, "Energy", true, 1, 5);
  if (!energy.ok) return energy;
  const soreness = opt(r.soreness, "Soreness", true, 1, 5);
  if (!soreness.ok) return soreness;
  if (r.pain_reported !== undefined && typeof r.pain_reported !== "boolean") {
    return { ok: false, message: "pain_reported must be a boolean." };
  }
  return {
    ok: true,
    value: {
      local_date: r.local_date,
      sleep_hours: sleep.value,
      energy: energy.value,
      soreness: soreness.value,
      pain_reported: r.pain_reported === true,
    },
  };
}

/** GET /v1/recovery/map — per-muscle estimated readiness for the last 7 days. Advisory only; render `disclaimer`. */
export function getRecoveryMap(token: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<RecoveryMap>("/v1/recovery/map", { ...opts, token });
}

/** GET /v1/recovery/checkins/:date — the stored row for one local date. 404 `not_found` means no check-in yet. */
export function getRecoveryCheckin(token: string, localDate: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<RecoveryCheckin>(`/v1/recovery/checkins/${encodeURIComponent(localDate)}`, { ...opts, token });
}

/**
 * POST /v1/recovery/checkins — records (or updates, same local_date upserts)
 * today's check-in and returns the computed readiness heuristic. `checkin.id`
 * is the client-generated row id and `idempotencyKey` the operation id.
 * Readiness is a transparent heuristic, not a medical assessment — render
 * `explanation` verbatim.
 */
export function submitRecoveryCheckin(token: string, checkin: { id: string } & CheckinInput, idempotencyKey: string, opts: Partial<ApiFetchOptions> = {}) {
  const body: Record<string, unknown> = { id: checkin.id, local_date: checkin.local_date, pain_reported: checkin.pain_reported };
  if (checkin.sleep_hours !== null) body.sleep_hours = checkin.sleep_hours;
  if (checkin.energy !== null) body.energy = checkin.energy;
  if (checkin.soreness !== null) body.soreness = checkin.soreness;
  return apiFetch<CheckinResponse>("/v1/recovery/checkins", { ...opts, token, method: "POST", body, idempotencyKey });
}

// ---- Progression suggestion (F17; mirrors domain progression.ts + routes-insights.ts) ----

/** Mirrors `Recommendation.action` — 'insufficient_data' means not enough logged sets yet. */
export const PROGRESSION_ACTIONS = ["increase", "hold", "decrease", "insufficient_data"] as const;
export type ProgressionAction = (typeof PROGRESSION_ACTIONS)[number];

/**
 * Envelope `data` of POST /v1/progression/suggest — an advisory suggestion only.
 * `weightKg` is null for 'insufficient_data' and 'hold' answers with no working
 * weight. Always render `disclaimer` verbatim; never present as a command.
 */
export type ProgressionSuggestion = {
  action: ProgressionAction;
  weightKg: number | null;
  reason: string;
  confidence: "low" | "medium" | "high";
  disclaimer: string;
};

export type SuggestInput = { exercise_id: string; rep_min: number; rep_max: number; pain_reported: boolean };

/**
 * Validates the progression-suggestion form against the route's SuggestBody
 * schema (exercise_id uuid, rep_min/rep_max ints 1–100, rep_max >= rep_min,
 * pain_reported boolean defaulting to false).
 */
export function parseSuggestInput(raw: unknown): { ok: true; value: SuggestInput } | { ok: false; message: string } {
  const r = (typeof raw === "object" && raw !== null ? raw : {}) as Record<string, unknown>;
  if (!isUuid(r.exercise_id)) {
    return { ok: false, message: "Pick an exercise to get a suggestion for." };
  }
  const rep = (v: unknown, name: string): { ok: true; value: number } | { ok: false; message: string } => {
    const n = Number(v);
    if (!Number.isInteger(n) || n < 1 || n > 100) {
      return { ok: false, message: `${name} must be a whole number between 1 and 100.` };
    }
    return { ok: true, value: n };
  };
  const min = rep(r.rep_min, "Minimum reps");
  if (!min.ok) return min;
  const max = rep(r.rep_max, "Maximum reps");
  if (!max.ok) return max;
  if (max.value < min.value) {
    return { ok: false, message: "Maximum reps must be greater than or equal to minimum reps." };
  }
  if (r.pain_reported !== undefined && typeof r.pain_reported !== "boolean") {
    return { ok: false, message: "pain_reported must be a boolean." };
  }
  return { ok: true, value: { exercise_id: r.exercise_id, rep_min: min.value, rep_max: max.value, pain_reported: r.pain_reported === true } };
}

/**
 * POST /v1/progression/suggest — a bounded suggestion computed from the caller's
 * own logged sets. Read-only despite the POST; no idempotency key required.
 * Advisory only — the API never applies the suggested weight.
 */
export function suggestProgression(token: string, input: SuggestInput, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<ProgressionSuggestion>("/v1/progression/suggest", { ...opts, token, method: "POST", body: input });
}

// ---- Fitness assessments (F30; mirrors domain assessments.ts + routes-assessments.ts) ----

/** Mirrors `AssessmentProtocol.metric`. */
export const ASSESSMENT_METRICS = ["reps", "seconds", "cm"] as const;
export type AssessmentMetric = (typeof ASSESSMENT_METRICS)[number];

/** Mirrors `AssessmentProtocol.direction` — whether a bigger or smaller number is better. */
export const ASSESSMENT_DIRECTIONS = ["higher", "lower"] as const;
export type AssessmentDirection = (typeof ASSESSMENT_DIRECTIONS)[number];

/** Mirrors `AssessmentProtocol` — one approved benchmark protocol from the fixed catalog. */
export type AssessmentProtocol = {
  code: string;
  name: string;
  metric: AssessmentMetric;
  direction: AssessmentDirection;
  min: number;
  max: number;
  instructions: string;
};

/** Mirrors the `conditions` object on a result row (fatigued flag + free-text notes). */
export type AssessmentConditions = { fatigued?: boolean; notes?: string };

/** Mirrors the rowOut projection in routes-assessments.ts — one logged result. */
export type AssessmentResult = {
  id: string;
  protocol: string;
  value: number;
  metric: AssessmentMetric;
  conditions: AssessmentConditions;
  local_date: string;
  created_at: string;
  version: number;
};

/**
 * Envelope `data` of GET /v1/assessments/:protocol/compare. 'baseline' = one
 * result so far; 'compared' = latest vs previous with a direction-aware
 * `improved` flag and an optional `caveat` (render verbatim when non-null).
 * The API returns 404 instead of a payload when the protocol has no results.
 */
export type AssessmentComparison =
  | { status: "baseline"; protocol: string; value: number }
  | { status: "compared"; protocol: string; latest: number; previous: number; delta: number; improved: boolean; caveat: string | null };

/** Envelope `data` of GET /v1/assessments/protocols. */
export type AssessmentProtocolList = { protocols: AssessmentProtocol[] };

/** Envelope `data` of GET /v1/assessments. */
export type AssessmentResultList = { results: AssessmentResult[] };

const PROTOCOL_CODE_RE = /^[a-z][a-z0-9_]{1,40}$/;

/** True for a catalog protocol code (lowercase slug 2–41 chars, matching the route's regex). */
export function isProtocolCode(value: unknown): value is string {
  return typeof value === "string" && PROTOCOL_CODE_RE.test(value);
}

export const ASSESSMENT_NOTES_MAX = 500;

export type AssessmentInput = { protocol: string; value: number; local_date: string; conditions: AssessmentConditions };

/**
 * Validates client-controlled result-form input against the `CreateResult`
 * contract: protocol must be a catalog code (validated against the fetched
 * `protocols` so the min/max range check can run client-side too), value a
 * finite number inside the protocol range, local_date strict YYYY-MM-DD,
 * notes trimmed to 500 chars, fatigued a boolean (omitted when false).
 */
export function parseAssessmentInput(
  raw: unknown,
  protocols: AssessmentProtocol[],
): { ok: true; value: AssessmentInput } | { ok: false; message: string } {
  const r = (typeof raw === "object" && raw !== null ? raw : {}) as Record<string, unknown>;
  const protocol = protocols.find((p) => p.code === r.protocol);
  if (!protocol) {
    return { ok: false, message: "Pick an assessment protocol from the catalog." };
  }
  const value = Number(r.value);
  if (!Number.isFinite(value)) {
    return { ok: false, message: `Value must be a number (${protocol.min}–${protocol.max} ${protocol.metric}).` };
  }
  if (value < protocol.min || value > protocol.max) {
    return { ok: false, message: `Value must be ${protocol.min}–${protocol.max} ${protocol.metric} for ${protocol.name}.` };
  }
  if (!isDateOnly(r.local_date)) {
    return { ok: false, message: "Result date must be a valid calendar date (YYYY-MM-DD)." };
  }
  const conditions: AssessmentConditions = {};
  if (r.fatigued === true) conditions.fatigued = true;
  else if (r.fatigued !== undefined && typeof r.fatigued !== "boolean") {
    return { ok: false, message: "fatigued must be a boolean." };
  }
  if (typeof r.notes === "string") {
    const notes = r.notes.trim();
    if (notes.length > ASSESSMENT_NOTES_MAX) {
      return { ok: false, message: `Notes must be ${ASSESSMENT_NOTES_MAX} characters or fewer.` };
    }
    if (notes.length > 0) conditions.notes = notes;
  }
  return { ok: true, value: { protocol: protocol.code, value, local_date: r.local_date, conditions } };
}

/** GET /v1/assessments/protocols — the fixed benchmark catalog (published; same for every caller). */
export function listAssessmentProtocols(token: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<AssessmentProtocolList>("/v1/assessments/protocols", { ...opts, token });
}

/** GET /v1/assessments — the caller's results oldest-first; `protocol` narrows to one catalog code. */
export function listAssessments(token: string, protocol?: string, opts: Partial<ApiFetchOptions> = {}) {
  const q = protocol ? `?protocol=${encodeURIComponent(protocol)}` : "";
  return apiFetch<AssessmentResultList>(`/v1/assessments${q}`, { ...opts, token });
}

/**
 * POST /v1/assessments — records one result. `result.id` is the client-generated
 * row id and `idempotencyKey` the operation id (the API stores it as
 * client_operation_id), so a retried submit replays instead of double-logging.
 * The API re-validates value against the protocol range server-side (422).
 */
export function createAssessment(
  token: string,
  result: { id: string } & AssessmentInput,
  idempotencyKey: string,
  opts: Partial<ApiFetchOptions> = {},
) {
  const body: Record<string, unknown> = { id: result.id, protocol: result.protocol, value: result.value, local_date: result.local_date };
  if (result.conditions.fatigued !== undefined || result.conditions.notes !== undefined) {
    body.conditions = result.conditions;
  }
  return apiFetch<AssessmentResult>("/v1/assessments", { ...opts, token, method: "POST", body, idempotencyKey });
}

/**
 * GET /v1/assessments/:protocol/compare — latest vs previous within one
 * protocol. Returns 'baseline' with a single result; 404 when the protocol has
 * no results yet (callers treat 404 as "no history", not an error).
 */
export function compareAssessments(token: string, protocol: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<AssessmentComparison>(`/v1/assessments/${encodeURIComponent(protocol)}/compare`, { ...opts, token });
}

/** DELETE /v1/assessments/:id — removes one result row; 404 when it doesn't exist. Idempotency-Key required. */
export function deleteAssessment(token: string, resultId: string, idempotencyKey: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<{ id: string; deleted: true }>(`/v1/assessments/${encodeURIComponent(resultId)}`, {
    ...opts,
    token,
    method: "DELETE",
    idempotencyKey,
  });
}

// ---- Custom workout routines (F12/F14; mirrors contracts/src/training.ts + routes-training.ts) ----

/** Mirrors `RoutineExercise` — one ordered entry of a routine's flat exercise list. */
export type RoutineExercise = {
  id: string;
  exercise_id: string;
  position: number;
  target_sets: number;
  rep_min: number;
  rep_max: number;
  rest_seconds: number;
};

/** Mirrors `Routine` — the envelope `data` of the /v1/routines endpoints. */
export type Routine = {
  id: string;
  name: string;
  archived: boolean;
  version: number;
  exercises: RoutineExercise[];
};

/** The user-editable fields of one routine exercise (everything except the row id). */
export type RoutineExerciseFields = {
  exercise_id: string;
  target_sets: number;
  rep_min: number;
  rep_max: number;
  rest_seconds: number;
};

/** POST /v1/routines exercises item — the contract requires a client-generated row id. */
export type RoutineExerciseInput = { id: string } & RoutineExerciseFields;

/** PATCH /v1/routines exercises item — the API replaces the whole list; omitted ids get fresh uuids. */
export type RoutineExercisePatch = { id?: string } & RoutineExerciseFields;

/** PATCH /v1/routines/:id body — at least one field required (contract `.refine`). */
export type RoutinePatch = {
  name?: string;
  archived?: boolean;
  exercises?: RoutineExercisePatch[];
};

export const ROUTINE_NAME_MAX = 80;
export const ROUTINE_MAX_EXERCISES = 30;
export const ROUTINE_SETS_MAX = 20;
export const ROUTINE_REPS_MAX = 100;
export const ROUTINE_REST_MAX_SECONDS = 900;
/** The API's rest_seconds default when the field is omitted. */
export const ROUTINE_REST_DEFAULT_SECONDS = 90;

/** Validated create/update payload for a routine (name plus its ordered exercise list). */
export type RoutineInput = { name: string; exercises: RoutineExercisePatch[] };

/** Validates a routine name against the contract (trimmed, 1–80 chars). */
export function parseRoutineName(raw: unknown): { ok: true; value: string } | { ok: false; message: string } {
  const name = typeof raw === "string" ? raw.trim() : "";
  if (name.length < 1 || name.length > ROUTINE_NAME_MAX) {
    return { ok: false, message: `Routine name must be 1–${ROUTINE_NAME_MAX} characters.` };
  }
  return { ok: true, value: name };
}

/**
 * Validates one exercise row against the `RoutineExerciseInput`/`RoutineExercisePatch`
 * contract: `exercise_id` uuid, `id` optional uuid, target_sets int 1–20,
 * rep_min/rep_max int 1–100 with rep_max >= rep_min, rest_seconds int 0–900
 * (blank falls back to the API's 90s default).
 */
export function parseRoutineExercise(raw: unknown): { ok: true; value: RoutineExercisePatch } | { ok: false; message: string } {
  const r = (typeof raw === "object" && raw !== null ? raw : {}) as Record<string, unknown>;
  if (r.id !== undefined && r.id !== null && !isUuid(r.id)) {
    return { ok: false, message: "Exercise row id must be a uuid when provided." };
  }
  if (!isUuid(r.exercise_id)) {
    return { ok: false, message: "Pick an exercise from the catalog." };
  }
  const int = (v: unknown, name: string, lo: number, hi: number): { ok: true; value: number } | { ok: false; message: string } => {
    const n = Number(v);
    if (!Number.isInteger(n) || n < lo || n > hi) {
      return { ok: false, message: `${name} must be a whole number between ${lo} and ${hi}.` };
    }
    return { ok: true, value: n };
  };
  const sets = int(r.target_sets, "Sets", 1, ROUTINE_SETS_MAX);
  if (!sets.ok) return sets;
  const repMin = int(r.rep_min, "Minimum reps", 1, ROUTINE_REPS_MAX);
  if (!repMin.ok) return repMin;
  const repMax = int(r.rep_max, "Maximum reps", 1, ROUTINE_REPS_MAX);
  if (!repMax.ok) return repMax;
  if (repMax.value < repMin.value) {
    return { ok: false, message: "Maximum reps must be greater than or equal to minimum reps." };
  }
  let rest = ROUTINE_REST_DEFAULT_SECONDS;
  if (r.rest_seconds !== undefined && r.rest_seconds !== null && r.rest_seconds !== "") {
    const parsed = int(r.rest_seconds, "Rest", 0, ROUTINE_REST_MAX_SECONDS);
    if (!parsed.ok) return parsed;
    rest = parsed.value;
  }
  const value: RoutineExercisePatch = {
    exercise_id: r.exercise_id,
    target_sets: sets.value,
    rep_min: repMin.value,
    rep_max: repMax.value,
    rest_seconds: rest,
  };
  if (typeof r.id === "string") value.id = r.id;
  return { ok: true, value };
}

/** Validates the ordered exercise list (array of at most 30 contract-shaped rows). */
export function parseRoutineExerciseList(raw: unknown): { ok: true; value: RoutineExercisePatch[] } | { ok: false; message: string } {
  if (!Array.isArray(raw) || raw.length > ROUTINE_MAX_EXERCISES) {
    return { ok: false, message: `Exercises must be a list of at most ${ROUTINE_MAX_EXERCISES} items.` };
  }
  const exercises: RoutineExercisePatch[] = [];
  for (const [i, item] of raw.entries()) {
    const parsed = parseRoutineExercise(item);
    if (!parsed.ok) return { ok: false, message: `Exercise ${i + 1}: ${parsed.message}` };
    exercises.push(parsed.value);
  }
  return { ok: true, value: exercises };
}

/**
 * Validates client-controlled routine create/edit input against the
 * `CreateRoutine` contract (name 1–80 trimmed, exercises an ordered list of at
 * most 30 rows). An omitted `exercises` key defaults to an empty list, like the
 * API schema.
 */
export function parseRoutineInput(raw: unknown): { ok: true; value: RoutineInput } | { ok: false; message: string } {
  const r = (typeof raw === "object" && raw !== null ? raw : {}) as Record<string, unknown>;
  const name = parseRoutineName(r.name);
  if (!name.ok) return name;
  const exercises = parseRoutineExerciseList(r.exercises === undefined ? [] : r.exercises);
  if (!exercises.ok) return exercises;
  return { ok: true, value: { name: name.value, exercises: exercises.value } };
}

/** GET /v1/routines — the caller's unarchived routines, newest first, each with its exercise list. */
export function listRoutines(token: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<Routine[]>("/v1/routines", { ...opts, token });
}

/** GET /v1/routines/:id — one routine with exercises. 404 for unknown ids (RLS hides other owners' rows). */
export function getRoutine(token: string, routineId: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<Routine>(`/v1/routines/${encodeURIComponent(routineId)}`, { ...opts, token });
}

/**
 * POST /v1/routines — creates a routine (201). `routine.id` and each exercise
 * row id are client-generated and `idempotencyKey` is the operation id, so a
 * retried submit replays the stored response instead of inserting twice.
 * The API returns 422 when any exercise_id isn't a published catalog row.
 */
export function createRoutine(
  token: string,
  routine: { id: string; name: string; exercises: RoutineExerciseInput[] },
  idempotencyKey: string,
  opts: Partial<ApiFetchOptions> = {},
) {
  return apiFetch<Routine>("/v1/routines", {
    ...opts,
    token,
    method: "POST",
    body: { id: routine.id, name: routine.name, exercises: routine.exercises },
    idempotencyKey,
  });
}

/**
 * PATCH /v1/routines/:id — renames, toggles `archived`, or replaces the ordered
 * exercise list (positions are the array indexes). Guarded by If-Match
 * (`"N"`, the version last read); every API mutation also requires an
 * Idempotency-Key. A stale version returns 409 `conflict` with the current row.
 */
export function updateRoutine(
  token: string,
  routineId: string,
  patch: RoutinePatch,
  ifMatchVersion: number,
  idempotencyKey: string,
  opts: Partial<ApiFetchOptions> = {},
) {
  return apiFetch<Routine>(`/v1/routines/${encodeURIComponent(routineId)}`, {
    ...opts,
    token,
    method: "PATCH",
    body: patch,
    ifMatch: ifMatchVersion,
    idempotencyKey,
  });
}

/** DELETE /v1/routines/:id — removes the routine, guarded by If-Match; Idempotency-Key required like every mutation. */
export function deleteRoutine(token: string, routineId: string, ifMatchVersion: number, idempotencyKey: string, opts: Partial<ApiFetchOptions> = {}) {
  return apiFetch<{ id: string; deleted: true }>(`/v1/routines/${encodeURIComponent(routineId)}`, {
    ...opts,
    token,
    method: "DELETE",
    ifMatch: ifMatchVersion,
    idempotencyKey,
  });
}

/**
 * POST /v1/routines/:id/copy — duplicates a routine and its exercise list into a
 * new row (201). `copy.id` is the client-generated row id; an omitted `name`
 * makes the API use "<name> (copy)". 404 for unknown source ids.
 */
export function copyRoutine(token: string, routineId: string, copy: { id: string; name?: string }, idempotencyKey: string, opts: Partial<ApiFetchOptions> = {}) {
  const body: { id: string; name?: string } = { id: copy.id };
  if (copy.name !== undefined) body.name = copy.name;
  return apiFetch<Routine>(`/v1/routines/${encodeURIComponent(routineId)}/copy`, {
    ...opts,
    token,
    method: "POST",
    body,
    idempotencyKey,
  });
}
