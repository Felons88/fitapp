"use client";

import { useId, useState, useTransition } from "react";
import type { NotificationCategory, NotificationPreferences } from "@/lib/api";
import { NOTIFICATION_CATEGORIES } from "@/lib/api";
import { loadPreferences, savePreferences, type ActionError } from "./actions";

const CATEGORY_META: Record<NotificationCategory, { label: string; description: string }> = {
  workout_reminders: {
    label: "Workout reminders",
    description: "Nudges when a planned session is coming up or overdue.",
  },
  recovery_reminders: {
    label: "Recovery reminders",
    description: "Prompts to rest or deload when your recent training load suggests fatigue.",
  },
  hydration_reminders: {
    label: "Hydration reminders",
    description: "Reminders to log water through the day.",
  },
  weekly_report: {
    label: "Weekly report",
    description: "A summary of your training week, delivered once a week.",
  },
  prs: {
    label: "Personal records",
    description: "Alerts when you set a new PR.",
  },
  achievements: {
    label: "Achievements",
    description: "Badges and milestone unlocks.",
  },
  challenge_updates: {
    label: "Challenge updates",
    description: "Progress and results for challenges you have joined.",
  },
  friend_activity: {
    label: "Friend activity",
    description: "Updates when friends you follow train or hit milestones.",
  },
  security: {
    label: "Security",
    description: "Sign-in alerts and account changes. Recommended on.",
  },
};

type ToggleProps = {
  on: boolean;
  disabled: boolean;
  labelId: string;
  onToggle: () => void;
};

function Toggle({ on, disabled, labelId, onToggle }: ToggleProps) {
  return (
    <button
      type="button"
      aria-pressed={on}
      aria-labelledby={labelId}
      disabled={disabled}
      onClick={onToggle}
      className={`relative mt-1 h-7 w-12 shrink-0 rounded-full border transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50 ${
        on ? "border-lime bg-lime" : "border-white/20 bg-background"
      }`}
    >
      <span className="sr-only">{on ? "On" : "Off"}</span>
      <span
        aria-hidden
        className={`absolute top-1/2 h-5 w-5 -translate-y-1/2 rounded-full transition-all ${on ? "left-6 bg-background" : "left-1 bg-muted"}`}
      />
    </button>
  );
}

/**
 * Editable notification preferences. PUT is a full replace guarded by the row
 * version, so edits are staged locally and committed with one Save. A 409
 * conflict means another session saved first — the client must reload the
 * latest version before saving again.
 */
export function PreferencesForm({ initial }: { initial: NotificationPreferences }) {
  const uid = useId();
  const [categories, setCategories] = useState<Record<NotificationCategory, boolean>>(initial.categories);
  const [pushEnabled, setPushEnabled] = useState(initial.push_enabled);
  const [quietEnabled, setQuietEnabled] = useState(initial.quiet_hours !== null);
  const [quietStart, setQuietStart] = useState(initial.quiet_hours?.start ?? "22:00");
  const [quietEnd, setQuietEnd] = useState(initial.quiet_hours?.end ?? "07:00");
  const [timezone, setTimezone] = useState(initial.timezone);
  const [version, setVersion] = useState(initial.version);
  const [notice, setNotice] = useState<string | null>(null);
  const [error, setError] = useState<ActionError | null>(null);
  const [pending, startTransition] = useTransition();

  const rehydrate = (prefs: NotificationPreferences) => {
    setCategories(prefs.categories);
    setPushEnabled(prefs.push_enabled);
    setQuietEnabled(prefs.quiet_hours !== null);
    setQuietStart(prefs.quiet_hours?.start ?? "22:00");
    setQuietEnd(prefs.quiet_hours?.end ?? "07:00");
    setTimezone(prefs.timezone);
    setVersion(prefs.version);
  };

  const save = () => {
    setNotice(null);
    setError(null);
    const payload = {
      categories,
      quiet_hours: quietEnabled ? { start: quietStart, end: quietEnd } : null,
      timezone: timezone.trim() || "UTC",
      push_enabled: pushEnabled,
    };
    startTransition(async () => {
      const res = await savePreferences(payload, version);
      if (res.ok) {
        rehydrate(res.value);
        setNotice(`Saved — preferences are now at version ${res.value.version}.`);
      } else {
        setError(res.error);
      }
    });
  };

  const reloadLatest = () => {
    setNotice(null);
    startTransition(async () => {
      const res = await loadPreferences();
      if (res.ok) {
        rehydrate(res.value);
        setError(null);
        setNotice(`Reloaded the latest preferences (version ${res.value.version}). Re-apply your changes and save again.`);
      } else {
        setError(res.error);
      }
    });
  };

  return (
    <section aria-labelledby="prefs-heading" className="flex flex-col gap-6">
      <div>
        <h2 id="prefs-heading" className="text-xl font-bold">
          Notification preferences
        </h2>
        <p className="mt-1 text-sm text-muted">
          Choose which categories can reach you, when to stay quiet, and whether push delivery is on. Saving replaces the whole
          preference set at once.
          {version === 0 ? " No preferences saved yet — your first save creates them." : ` Current version ${version}.`}
        </p>
      </div>

      <ul className="flex flex-col gap-3">
        {NOTIFICATION_CATEGORIES.map((category) => {
          const meta = CATEGORY_META[category];
          const labelId = `${uid}-cat-${category}`;
          return (
            <li key={category} className="flex items-start justify-between gap-6 rounded-2xl border border-white/10 bg-surface/70 p-5">
              <div className="min-w-0">
                <h3 className="font-bold" id={labelId}>
                  {meta.label}
                </h3>
                <p className="mt-1 text-sm text-muted">{meta.description}</p>
              </div>
              <Toggle
                on={categories[category]}
                disabled={pending}
                labelId={labelId}
                onToggle={() => setCategories((c) => ({ ...c, [category]: !c[category] }))}
              />
            </li>
          );
        })}
      </ul>

      <div className="flex flex-col gap-5 rounded-2xl border border-white/10 bg-surface/70 p-5">
        <div className="flex items-start justify-between gap-6">
          <div className="min-w-0">
            <h3 className="font-bold" id={`${uid}-push`}>
              Push delivery
            </h3>
            <p className="mt-1 text-sm text-muted">Master switch for delivering notifications to your registered devices.</p>
          </div>
          <Toggle on={pushEnabled} disabled={pending} labelId={`${uid}-push`} onToggle={() => setPushEnabled((v) => !v)} />
        </div>

        <div className="border-t border-white/10 pt-5">
          <div className="flex items-start justify-between gap-6">
            <div className="min-w-0">
              <h3 className="font-bold" id={`${uid}-quiet`}>
                Quiet hours
              </h3>
              <p className="mt-1 text-sm text-muted">Suppress non-urgent notifications between these times each day.</p>
            </div>
            <Toggle on={quietEnabled} disabled={pending} labelId={`${uid}-quiet`} onToggle={() => setQuietEnabled((v) => !v)} />
          </div>
          {quietEnabled && (
            <div className="mt-4 flex flex-wrap items-center gap-3">
              <label htmlFor={`${uid}-quiet-start`} className="text-sm text-muted">
                From
              </label>
              <input
                id={`${uid}-quiet-start`}
                type="time"
                value={quietStart}
                onChange={(e) => setQuietStart(e.target.value)}
                className="rounded-xl border border-white/15 bg-background px-3 py-2 text-sm text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
              />
              <label htmlFor={`${uid}-quiet-end`} className="text-sm text-muted">
                until
              </label>
              <input
                id={`${uid}-quiet-end`}
                type="time"
                value={quietEnd}
                onChange={(e) => setQuietEnd(e.target.value)}
                className="rounded-xl border border-white/15 bg-background px-3 py-2 text-sm text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
              />
              <p className="w-full text-xs text-muted/70">Quiet hours may span midnight — e.g. 22:00 until 07:00.</p>
            </div>
          )}
        </div>

        <div className="border-t border-white/10 pt-5">
          <label htmlFor={`${uid}-tz`} className="font-bold">
            Timezone
          </label>
          <p className="mt-1 text-sm text-muted">IANA timezone used for quiet hours and scheduled sends — e.g. America/Toronto.</p>
          <input
            id={`${uid}-tz`}
            type="text"
            value={timezone}
            onChange={(e) => setTimezone(e.target.value)}
            autoComplete="off"
            spellCheck={false}
            placeholder="UTC"
            className="mt-3 w-full max-w-xs rounded-2xl border border-white/15 bg-background px-4 py-2.5 font-mono text-sm text-foreground placeholder:text-muted/50 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
          />
        </div>
      </div>

      <div className="flex flex-wrap items-center gap-3">
        <button
          type="button"
          onClick={save}
          disabled={pending}
          className="rounded-2xl bg-lime px-5 py-2.5 text-sm font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50"
        >
          {pending ? "Saving…" : "Save preferences"}
        </button>
        {notice && (
          <p role="status" className="text-sm text-lime">
            {notice}
          </p>
        )}
      </div>

      {error && (
        <div role="alert" className="rounded-2xl border border-red-400/30 bg-red-400/10 px-5 py-4 text-sm text-red-200">
          <p className="font-bold">{error.conflict ? "Settings changed elsewhere" : "Could not save preferences"}</p>
          <p className="mt-1">{error.message}</p>
          {error.conflict && (
            <button
              type="button"
              onClick={reloadLatest}
              disabled={pending}
              className="mt-3 rounded-2xl border border-red-300/50 px-4 py-2 text-sm font-bold text-red-100 transition-colors hover:bg-red-400/20 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-red-300 disabled:cursor-not-allowed disabled:opacity-50"
            >
              Reload latest
            </button>
          )}
        </div>
      )}
    </section>
  );
}
