import { z } from 'zod';

export const Tier = z.enum(['free', 'pro', 'elite']);
export type Tier = z.infer<typeof Tier>;

export const Meter = z.enum(['voice_seconds', 'coach_text_turns', 'food_photo_requests', 'video_review_minutes', 'equipment_scans']);
export type Meter = z.infer<typeof Meter>;

export const TierLimits = z.record(Meter, z.number().int().nonnegative());
export type TierLimits = z.infer<typeof TierLimits>;

/**
 * PROPOSED defaults (ADR-0010). Not market-validated. The server reads overrides from
 * the `tier_limits` table / config; clients never decide limits.
 * Manual workout tracking, local rep counting and local timers are never metered.
 */
export const DEFAULT_MONTHLY_LIMITS: Record<Tier, TierLimits> = {
  free: { voice_seconds: 0, coach_text_turns: 20, food_photo_requests: 0, video_review_minutes: 0, equipment_scans: 3 },
  pro: { voice_seconds: 7200, coach_text_turns: 300, food_photo_requests: 60, video_review_minutes: 20, equipment_scans: 30 },
  elite: { voice_seconds: 24000, coach_text_turns: 1000, food_photo_requests: 200, video_review_minutes: 60, equipment_scans: 100 },
};

export function remaining(tier: Tier, meter: Meter, used: number, overrides?: Partial<Record<Meter, number>>): number {
  const limit = overrides?.[meter] ?? DEFAULT_MONTHLY_LIMITS[tier][meter];
  return Math.max(0, limit - used);
}
