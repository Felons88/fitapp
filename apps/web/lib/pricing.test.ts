import { describe, expect, it } from "vitest";
import { formatMeterLimit, formatMinutes, formatSeconds, METERS, meterBullet, MONTHLY_LIMITS, NEVER_METERED, tierViewModels } from "./pricing";

describe("MONTHLY_LIMITS seed parity", () => {
  // Mirrors supabase/migrations/20261128000003_metering_and_outbox.sql —
  // if the seed changes, this test forces a deliberate marketing update.
  it("matches the tier_limits seed for every tier and meter", () => {
    expect(MONTHLY_LIMITS).toEqual({
      free: { voice_seconds: 0, coach_text_turns: 20, food_photo_requests: 0, video_review_minutes: 0, equipment_scans: 3 },
      pro: { voice_seconds: 7200, coach_text_turns: 300, food_photo_requests: 60, video_review_minutes: 20, equipment_scans: 30 },
      elite: { voice_seconds: 24000, coach_text_turns: 1000, food_photo_requests: 200, video_review_minutes: 60, equipment_scans: 100 },
    });
    for (const tier of Object.values(MONTHLY_LIMITS)) {
      expect(Object.keys(tier).sort()).toEqual([...METERS].sort());
    }
  });
});

describe("duration formatting", () => {
  it("formats seconds as hours and minutes", () => {
    expect(formatSeconds(7200)).toBe("2 hr");
    expect(formatSeconds(24000)).toBe("6 hr 40 min");
    expect(formatSeconds(0)).toBe("0 min");
  });

  it("formats minutes with mixed units", () => {
    expect(formatMinutes(20)).toBe("20 min");
    expect(formatMinutes(60)).toBe("1 hr");
    expect(formatMinutes(90)).toBe("1 hr 30 min");
  });
});

describe("meterBullet", () => {
  it("marks zero limits as excluded", () => {
    expect(meterBullet("voice_seconds", 0)).toEqual({ included: false, text: "No cloud voice coaching" });
  });

  it("formats voice seconds as a duration, not a raw number", () => {
    const b = meterBullet("voice_seconds", 7200);
    expect(b.included).toBe(true);
    expect(b.text).toContain("2 hr");
    expect(b.text).not.toContain("7200");
  });

  it("formats count-based meters with their units", () => {
    expect(meterBullet("coach_text_turns", 300).text).toContain("300");
    expect(meterBullet("video_review_minutes", 60).text).toContain("1 hr");
  });
});

describe("formatMeterLimit", () => {
  it("renders an em dash for meters not included on a tier", () => {
    expect(formatMeterLimit("voice_seconds", 0)).toBe("—");
    expect(formatMeterLimit("food_photo_requests", 0)).toBe("—");
  });

  it("formats time-based meters as durations", () => {
    expect(formatMeterLimit("voice_seconds", 24000)).toBe("6 hr 40 min");
    expect(formatMeterLimit("video_review_minutes", 20)).toBe("20 min");
  });

  it("formats count-based meters as plain numbers", () => {
    expect(formatMeterLimit("coach_text_turns", 1000)).toBe("1,000");
  });
});

describe("tierViewModels", () => {
  it("produces free, pro and elite cards in order with honest TBD pricing", () => {
    const tiers = tierViewModels();
    expect(tiers.map((t) => t.id)).toEqual(["free", "pro", "elite"]);
    for (const t of tiers) expect(t.price).toBe("TBD");
  });

  it("puts zero-limit meters in the free tier's excluded list", () => {
    const free = tierViewModels()[0];
    expect(free.excluded).toContain("No cloud voice coaching");
    expect(free.excluded).toContain("No food photo analysis");
    expect(free.excluded).toContain("No AI video form review");
    expect(free.included.some((b) => b.includes("20 AI coach text turns"))).toBe(true);
    expect(free.included.some((b) => b.includes("3 equipment scans"))).toBe(true);
  });

  it("elite has no excluded meters", () => {
    const elite = tierViewModels()[2];
    expect(elite.excluded).toEqual([]);
    expect(elite.included).toHaveLength(METERS.length);
  });

  it("never-metered items apply to every tier and mention manual logging", () => {
    expect(NEVER_METERED.some((b) => b.toLowerCase().includes("manual"))).toBe(true);
    expect(NEVER_METERED.some((b) => b.toLowerCase().includes("deletion"))).toBe(true);
  });
});
