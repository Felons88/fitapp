"use client";

import { useState, useTransition } from "react";
import type { ConsentPurpose, ConsentState } from "@/lib/api";
import { CONSENT_PURPOSES } from "@/lib/api";
import { setConsent } from "./actions";

const PURPOSE_META: Record<ConsentPurpose, { label: string; description: string; onByDefaultNote?: string }> = {
  camera_local: {
    label: "On-device camera tracking",
    description: "Pose estimation runs locally on your device for validated exercises. Video frames are processed in memory and never leave the device under this consent.",
  },
  voice_cloud: {
    label: "Cloud voice processing",
    description: "Voice commands are sent to our cloud for transcription so you can log hands-free. Off means the mic button stays disabled.",
  },
  food_photo_cloud: {
    label: "Food photo analysis",
    description: "Meal photos are uploaded for nutrition estimates. Photos are processed for your account only.",
  },
  video_cloud: {
    label: "Cloud form review",
    description: "Lift clips are uploaded so the coach can comment on your technique. Off keeps all video on-device.",
  },
  coach_memory: {
    label: "Coach memory",
    description: "Lets your coach remember context between sessions so guidance builds on your history. Off resets to a stateless coach.",
  },
  analytics: {
    label: "Product analytics",
    description: "Anonymized usage metrics that help us find bugs and improve the app. Never includes workout content.",
  },
  trainer_share: {
    label: "Trainer sharing",
    description: "Lets a trainer you invite view your logged sessions and progress. You can revoke sharing at any time.",
  },
  wearable_sync: {
    label: "Wearable sync",
    description: "Imports heart-rate and activity data from connected wearables into your training log.",
  },
};

type ToggleState = Record<ConsentPurpose, { granted: boolean; recorded_at: string | null }>;

function toState(initial: ConsentState[]): ToggleState {
  const map = Object.fromEntries(CONSENT_PURPOSES.map((p) => [p, { granted: false, recorded_at: null }])) as ToggleState;
  for (const c of initial) {
    if (c.purpose in map) map[c.purpose] = { granted: c.granted, recorded_at: c.recorded_at };
  }
  return map;
}

export function ConsentToggles({ initial }: { initial: ConsentState[] }) {
  const [state, setState] = useState<ToggleState>(() => toState(initial));
  const [error, setError] = useState<string | null>(null);
  const [, startTransition] = useTransition();
  const [busy, setBusy] = useState<ConsentPurpose | null>(null);

  const toggle = (purpose: ConsentPurpose) => {
    const next = !state[purpose].granted;
    setBusy(purpose);
    setError(null);
    startTransition(async () => {
      const res = await setConsent(purpose, next);
      setBusy(null);
      if (res.ok) {
        setState((s) => ({ ...s, [purpose]: { granted: res.value.granted, recorded_at: res.value.recorded_at } }));
      } else {
        setError(res.error.message);
      }
    });
  };

  return (
    <section aria-labelledby="consents-heading" className="flex flex-col gap-4">
      <div>
        <h2 id="consents-heading" className="text-xl font-bold">
          Data consents
        </h2>
        <p className="mt-1 text-sm text-muted">
          Every optional use of your data is off unless you turn it on. Changes are recorded instantly and can be revoked at any time.
        </p>
      </div>

      <ul className="flex flex-col gap-3">
        {CONSENT_PURPOSES.map((purpose) => {
          const meta = PURPOSE_META[purpose];
          const { granted, recorded_at } = state[purpose];
          const loading = busy === purpose;
          return (
            <li key={purpose} className="flex items-start justify-between gap-6 rounded-2xl border border-white/10 bg-surface/70 p-5">
              <div className="min-w-0">
                <h3 className="font-bold" id={`consent-${purpose}-label`}>
                  {meta.label}
                </h3>
                <p className="mt-1 text-sm text-muted">{meta.description}</p>
                <p className="mt-2 text-xs text-muted/70">
                  {recorded_at ? `Last changed ${new Date(recorded_at).toLocaleString()}` : "No choice recorded yet — treated as off."}
                </p>
              </div>
              <button
                type="button"
                aria-pressed={granted}
                aria-labelledby={`consent-${purpose}-label`}
                disabled={loading}
                onClick={() => toggle(purpose)}
                className={`relative mt-1 h-7 w-12 shrink-0 rounded-full border transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50 ${
                  granted ? "border-lime bg-lime" : "border-white/20 bg-background"
                }`}
              >
                <span className="sr-only">{granted ? "On" : "Off"}</span>
                <span
                  aria-hidden
                  className={`absolute top-1/2 h-5 w-5 -translate-y-1/2 rounded-full transition-all ${
                    granted ? "left-6 bg-background" : "left-1 bg-muted"
                  } ${loading ? "animate-pulse" : ""}`}
                />
              </button>
            </li>
          );
        })}
      </ul>

      {error && (
        <p role="alert" className="rounded-2xl border border-red-400/30 bg-red-400/10 px-5 py-3 text-sm text-red-200">
          {error}
        </p>
      )}
    </section>
  );
}
