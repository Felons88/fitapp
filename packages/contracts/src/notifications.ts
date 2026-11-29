import { z } from 'zod';
import { IsoTime, Uuid, Version } from './common.js';

// ---- F44 smart notifications ----

export const NotificationCategory = z
  .enum(['workout_reminders', 'recovery_reminders', 'hydration_reminders', 'weekly_report', 'prs', 'achievements', 'challenge_updates', 'friend_activity', 'security'])
  .openapi('NotificationCategory');
export type NotificationCategory = z.infer<typeof NotificationCategory>;

const hhmm = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'expected HH:MM 24h time');

export const QuietHours = z.object({ start: hhmm, end: hhmm }).strict().openapi('QuietHours');
export type QuietHours = z.infer<typeof QuietHours>;

export const NotificationCategories = z
  .object({
    workout_reminders: z.boolean(),
    recovery_reminders: z.boolean(),
    hydration_reminders: z.boolean(),
    weekly_report: z.boolean(),
    prs: z.boolean(),
    achievements: z.boolean(),
    challenge_updates: z.boolean(),
    friend_activity: z.boolean(),
    security: z.boolean(),
  })
  .strict()
  .openapi('NotificationCategories');

/** PUT body: full replace of the preference row; omitted fields reset to defaults. */
export const NotificationPreferencesPut = z
  .object({
    categories: NotificationCategories,
    quiet_hours: QuietHours.nullable().default(null),
    timezone: z.string().trim().min(1).max(64).default('UTC'),
    push_enabled: z.boolean().default(true),
  })
  .strict()
  .openapi('NotificationPreferencesPut');
export type NotificationPreferencesPut = z.infer<typeof NotificationPreferencesPut>;

export const NotificationPreferences = NotificationPreferencesPut.extend({ version: Version }).openapi('NotificationPreferences');

export const DevicePlatform = z.enum(['fcm', 'apns', 'web']).openapi('DevicePlatform');

export const RegisterDevice = z.object({ platform: DevicePlatform, token: z.string().trim().min(1).max(512) }).strict().openapi('RegisterDevice');

export const DeviceToken = z
  .object({
    id: Uuid,
    owner_id: Uuid,
    platform: DevicePlatform,
    token: z.string(),
    registered_at: IsoTime.nullable(),
    revoked_at: IsoTime.nullable(),
    version: Version,
  })
  .strict()
  .openapi('DeviceToken');

export const NotificationStatus = z.enum(['pending', 'sent', 'failed', 'skipped_pref', 'skipped_quiet']).openapi('NotificationStatus');

export const ScheduledNotification = z
  .object({
    id: Uuid,
    owner_id: Uuid,
    category: NotificationCategory,
    send_at: IsoTime,
    title: z.string(),
    body: z.string(),
    data: z.record(z.string(), z.unknown()),
    status: NotificationStatus,
    dedupe_key: z.string().nullable(),
    version: Version,
  })
  .strict()
  .openapi('ScheduledNotification');

export const NotificationSend = z
  .object({
    id: Uuid,
    scheduled_id: Uuid.nullable(),
    provider: z.string(),
    provider_id: z.string().nullable(),
    sent_at: IsoTime.nullable(),
    outcome: z.enum(['delivered', 'sent', 'failed']),
  })
  .strict()
  .openapi('NotificationSend');

export const NotificationFeed = z
  .object({ scheduled: z.array(ScheduledNotification), sends: z.array(NotificationSend) })
  .strict()
  .openapi('NotificationFeed');

export const TestNotification = z.object({ category: NotificationCategory }).strict().openapi('TestNotification');
