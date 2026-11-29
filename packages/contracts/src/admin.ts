import { z } from 'zod';
import { IsoTime, Uuid, Version } from './common.js';
import { Tier } from './entitlements.js';

// ---- F49 personal trainer portal ----

export const AppRole = z.enum(['member', 'trainer', 'admin', 'support']);
export const TrainerLinkStatus = z.enum(['pending', 'active', 'ended']);

export const TrainerClientInvite = z.object({ id: Uuid, client_id: Uuid }).strict().openapi('TrainerClientInvite');

// link_id defaults to the caller's single pending/active link; share_details is the
// client's consent gate for per-session detail (never photos or measurements).
export const TrainerLinkAction = z.object({ link_id: Uuid.optional(), share_details: z.boolean().optional() }).strict().openapi('TrainerLinkAction');

export const TrainerLink = z
  .object({ id: Uuid, trainer_id: Uuid, client_id: Uuid, status: TrainerLinkStatus, share_details: z.boolean(), created_at: IsoTime, version: Version })
  .strict()
  .openapi('TrainerLink');

export const ClientTrainerView = z
  .object({ incoming: z.array(TrainerLink), active: z.array(TrainerLink), ended: z.array(TrainerLink) })
  .strict()
  .openapi('ClientTrainerView');

// Aggregate training data only. recent_sessions is populated solely when the client
// enabled share_details; private media (photos, body measurements) has no access path.
export const TrainerClientSummary = z
  .object({
    client_id: Uuid,
    share_details: z.boolean(),
    workouts_30d: z.number().int().nonnegative(),
    last_active_at: IsoTime.nullable(),
    current_streak_days: z.number().int().nonnegative(),
    recent_sessions: z.array(z.object({ id: Uuid, title: z.string(), status: z.string(), started_at: IsoTime, ended_at: IsoTime.nullable() }).strict()),
  })
  .strict()
  .openapi('TrainerClientSummary');

// ---- F50 SaaS administration center ----

export const AdminUsersQuery = z
  .object({ page: z.coerce.number().int().min(1).default(1), page_size: z.coerce.number().int().min(1).max(100).default(25) })
  .strict();

export const AdminAuditQuery = z.object({ limit: z.coerce.number().int().min(1).max(200).default(50) }).strict();

export const AdminRoleUpdate = z.object({ role: AppRole }).strict().openapi('AdminRoleUpdate');

export const AdminUser = z.object({ id: Uuid, email: z.string(), created_at: IsoTime, tier: Tier }).strict().openapi('AdminUser');

export const AdminUserList = z
  .object({ users: z.array(AdminUser), total: z.number().int().nonnegative(), page: z.number().int().min(1), page_size: z.number().int().min(1).max(100) })
  .strict()
  .openapi('AdminUserList');

// Operational detail only — deliberately excludes photos, measurements and food logs.
export const AdminUserDetail = z
  .object({
    id: Uuid,
    email: z.string(),
    created_at: IsoTime,
    roles: z.array(AppRole),
    profile: z.object({ display_name: z.string().nullable(), unit_system: z.string() }).strict().nullable(),
    entitlement: z.object({ tier: Tier, source: z.string(), expires_at: IsoTime.nullable() }).strict().nullable(),
    deletion: z.object({ status: z.string(), requested_at: IsoTime, completed_at: IsoTime.nullable() }).strict().nullable(),
  })
  .strict()
  .openapi('AdminUserDetail');

export const AdminAuditEntry = z
  .object({ id: z.number().int(), actor_id: Uuid.nullable(), action: z.string(), target: z.string().nullable(), detail: z.record(z.string(), z.unknown()), created_at: IsoTime })
  .strict()
  .openapi('AdminAuditEntry');

export const AdminDeletion = z
  .object({ id: Uuid, owner_id: Uuid, status: z.string(), requested_at: IsoTime, completed_at: IsoTime.nullable() })
  .strict()
  .openapi('AdminDeletion');

export const AdminStats = z
  .object({ users_total: z.number().int().nonnegative(), users_by_tier: z.record(Tier, z.number().int().nonnegative()), workouts_last_30d: z.number().int().nonnegative() })
  .strict()
  .openapi('AdminStats');

export const AdminRoleResult = z.object({ user_id: Uuid, roles: z.array(AppRole) }).strict().openapi('AdminRoleResult');
