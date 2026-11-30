/**
 * View-model for the marketing pricing page.
 *
 * The monthly limits below mirror the `tier_limits` seed in
 * supabase/migrations/20261128000003_metering_and_outbox.sql and
 * DEFAULT_MONTHLY_LIMITS in packages/contracts/src/entitlements.ts (ADR-0010).
 * Both are marked PROPOSED and not market-validated — the server owns the real
 * numbers and may override them via the `tier_limits` table.
 *
 * Manual workout logging, local rep counting and local timers are never metered.
 *
 * This module is intentionally free of Next.js imports so it can be unit-tested.
 */

export type TierId = "free" | "pro" | "elite";

export type MeterId =
  | "voice_seconds"
  | "coach_text_turns"
  | "food_photo_requests"
  | "video_review_minutes"
  | "equipment_scans";

export const METERS: readonly MeterId[] = [
  "voice_seconds",
  "coach_text_turns",
  "food_photo_requests",
  "video_review_minutes",
  "equipment_scans",
] as const;

/** Monthly limits per tier. Must stay in sync with the tier_limits seed above. */
export const MONTHLY_LIMITS: Record<TierId, Record<MeterId, number>> = {
  free: { voice_seconds: 0, coach_text_turns: 20, food_photo_requests: 0, video_review_minutes: 0, equipment_scans: 3 },
  pro: { voice_seconds: 7200, coach_text_turns: 300, food_photo_requests: 60, video_review_minutes: 20, equipment_scans: 30 },
  elite: { voice_seconds: 24000, coach_text_turns: 1000, food_photo_requests: 200, video_review_minutes: 60, equipment_scans: 100 },
};

/** Human label for each meter, used to build honest feature bullets. */
const METER_INFO: Record<MeterId, { unit: string; included: (limit: string) => string; excluded: string }> = {
  voice_seconds: {
    unit: "seconds",
    included: (l) => `${l} of cloud voice coaching per month`,
    excluded: "No cloud voice coaching",
  },
  coach_text_turns: {
    unit: "turns",
    included: (l) => `${l} AI coach text turns per month`,
    excluded: "No AI coach text turns",
  },
  food_photo_requests: {
    unit: "requests",
    included: (l) => `${l} food photo analyses per month`,
    excluded: "No food photo analysis",
  },
  video_review_minutes: {
    unit: "minutes",
    included: (l) => `${l} of AI video form review per month`,
    excluded: "No AI video form review",
  },
  equipment_scans: {
    unit: "scans",
    included: (l) => `${l} equipment scans per month`,
    excluded: "No equipment scanning",
  },
};

/** Format a duration given in seconds as "2 hr", "6 hr 40 min" or "45 min". */
export function formatSeconds(totalSeconds: number): string {
  return formatMinutes(Math.floor(totalSeconds / 60));
}

/** Format a duration given in minutes as "2 hr", "1 hr 30 min" or "20 min". */
export function formatMinutes(totalMinutes: number): string {
  const hours = Math.floor(totalMinutes / 60);
  const minutes = totalMinutes % 60;
  if (hours > 0 && minutes > 0) return `${hours} hr ${minutes} min`;
  if (hours > 0) return `${hours} hr`;
  return `${minutes} min`;
}

/** One honest bullet describing a meter limit; zero means "not included". */
export function meterBullet(meter: MeterId, limit: number): { included: boolean; text: string } {
  const info = METER_INFO[meter];
  if (limit <= 0) return { included: false, text: info.excluded };
  const formatted = meter === "voice_seconds" ? formatSeconds(limit) : meter === "video_review_minutes" ? formatMinutes(limit) : String(limit);
  return { included: true, text: info.included(formatted) };
}

/**
 * Compact limit for a tier-comparison table cell: an em dash when the meter is
 * not included on that tier, durations for time-based meters, plain counts
 * otherwise.
 */
export function formatMeterLimit(meter: MeterId, limit: number): string {
  if (limit <= 0) return "—";
  if (meter === "voice_seconds") return formatSeconds(limit);
  if (meter === "video_review_minutes") return formatMinutes(limit);
  return limit.toLocaleString();
}

export type TierViewModel = {
  id: TierId;
  name: string;
  /** Honest price label — no numbers are committed to yet. */
  price: string;
  tagline: string;
  included: string[];
  excluded: string[];
};

const TIER_META: Record<TierId, { name: string; tagline: string }> = {
  free: { name: "Free", tagline: "Manual-first tracking with a taste of the AI coach." },
  pro: { name: "Pro", tagline: "Voice coaching, nutrition scans and video review for regular training." },
  elite: { name: "Elite", tagline: "The highest proposed monthly allowances for heavy AI use." },
};

/** Capabilities shared by every tier because they are never metered. */
export const NEVER_METERED: readonly string[] = [
  "Unlimited manual workout logging",
  "On-device rep counting and rest timers",
  "Offline-friendly tracking",
  "Full privacy controls: consent toggles, data export, account deletion",
];

/** Build the per-tier view-model for the pricing page. */
export function tierViewModels(): TierViewModel[] {
  return (Object.keys(MONTHLY_LIMITS) as TierId[]).map((id) => {
    const included: string[] = [];
    const excluded: string[] = [];
    for (const meter of METERS) {
      const bullet = meterBullet(meter, MONTHLY_LIMITS[id][meter]);
      (bullet.included ? included : excluded).push(bullet.text);
    }
    return { id, name: TIER_META[id].name, price: "TBD", tagline: TIER_META[id].tagline, included, excluded };
  });
}
