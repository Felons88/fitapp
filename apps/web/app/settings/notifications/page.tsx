import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import {
  ApiError,
  getNotificationFeed,
  getNotificationPreferences,
  type NotificationFeed,
  type NotificationPreferences,
  type NotificationStatus,
} from "@/lib/api";
import { PreferencesForm } from "./preferences-form";
import { DeviceSection } from "./device-section";

export const metadata: Metadata = {
  title: "Notifications",
  description: "Choose which RepSense notifications reach you, manage registered devices, and review recent sends.",
};

const SESSION_COOKIE = "session";

const STATUS_META: Record<NotificationStatus, { label: string; className: string }> = {
  sent: { label: "Sent", className: "border-lime/40 bg-lime/10 text-lime" },
  pending: { label: "Pending", className: "border-white/20 bg-surface text-muted" },
  failed: { label: "Failed", className: "border-red-400/40 bg-red-400/10 text-red-300" },
  skipped_pref: { label: "Skipped — preference off", className: "border-yellow-400/40 bg-yellow-400/10 text-yellow-300" },
  skipped_quiet: { label: "Skipped — quiet hours", className: "border-yellow-400/40 bg-yellow-400/10 text-yellow-300" },
};

const CATEGORY_LABELS: Record<string, string> = {
  workout_reminders: "Workout reminder",
  recovery_reminders: "Recovery reminder",
  hydration_reminders: "Hydration reminder",
  weekly_report: "Weekly report",
  prs: "Personal record",
  achievements: "Achievement",
  challenge_updates: "Challenge update",
  friend_activity: "Friend activity",
  security: "Security",
};

function SignInRequired() {
  return (
    <section aria-labelledby="signed-out" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
      <h2 id="signed-out" className="text-xl font-bold">
        Sign in required
      </h2>
      <p className="mt-2 text-sm text-muted">
        Notification preferences are tied to your account, so this page needs an active session. There is no public sign-in flow in
        this alpha yet — if you reached this page, your session has expired or was never created. Use the app to sign in, then
        return here.
      </p>
    </section>
  );
}

function ApiDown({ message }: { message: string }) {
  return (
    <section role="alert" className="rounded-2xl border border-red-400/30 bg-red-400/10 p-6">
      <h2 className="text-xl font-bold text-red-300">Notifications service unavailable</h2>
      <p className="mt-2 text-sm text-red-200">{message}</p>
      <p className="mt-2 text-sm text-muted">Your settings are unchanged. Reload the page to try again.</p>
    </section>
  );
}

function Loading() {
  return (
    <div className="flex flex-col gap-4" aria-busy="true" aria-label="Loading notification settings">
      {[0, 1, 2].map((i) => (
        <div key={i} className="h-32 animate-pulse rounded-2xl border border-white/10 bg-surface/40" />
      ))}
    </div>
  );
}

function FeedList({ feed }: { feed: NotificationFeed | null }) {
  if (feed === null) {
    return (
      <section aria-labelledby="feed-heading" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
        <h2 id="feed-heading" className="text-xl font-bold">
          Recent notifications
        </h2>
        <p className="mt-2 text-sm text-muted">The notification feed could not be loaded. Your preferences above are unaffected.</p>
      </section>
    );
  }
  return (
    <section aria-labelledby="feed-heading" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
      <h2 id="feed-heading" className="text-xl font-bold">
        Recent notifications
      </h2>
      <p className="mt-1 text-sm text-muted">The last 50 scheduled notifications for your account and their delivery status.</p>

      {feed.scheduled.length === 0 ? (
        <p className="mt-4 text-sm text-muted">Nothing scheduled yet — notifications will appear here once the app queues them.</p>
      ) : (
        <ul className="mt-4 flex flex-col gap-3">
          {feed.scheduled.map((n) => {
            const meta = STATUS_META[n.status] ?? { label: n.status, className: "border-white/20 bg-surface text-muted" };
            return (
              <li key={n.id} className="flex items-start justify-between gap-4 rounded-2xl border border-white/10 bg-background/60 p-4">
                <div className="min-w-0">
                  <p className="text-sm font-bold">{n.title}</p>
                  {n.body && <p className="mt-0.5 text-sm text-muted">{n.body}</p>}
                  <p className="mt-1.5 text-xs text-muted/70">
                    {CATEGORY_LABELS[n.category] ?? n.category} · scheduled{" "}
                    {n.send_at ? new Date(n.send_at).toLocaleString() : "—"}
                  </p>
                </div>
                <span
                  className={`shrink-0 rounded-full border px-3 py-1 text-xs font-bold ${meta.className}`}
                  aria-label={`Status: ${meta.label}`}
                >
                  {meta.label}
                </span>
              </li>
            );
          })}
        </ul>
      )}

      {feed.sends.length > 0 && (
        <div className="mt-6 border-t border-white/10 pt-5">
          <h3 className="text-sm font-bold text-muted">Delivery log</h3>
          <ul className="mt-2 flex flex-col gap-1.5">
            {feed.sends.map((s) => (
              <li key={s.id} className="flex items-baseline justify-between gap-4 text-xs text-muted">
                <span className="truncate font-mono">{s.provider}</span>
                <span>
                  {s.outcome}
                  {s.sent_at ? ` · ${new Date(s.sent_at).toLocaleString()}` : ""}
                </span>
              </li>
            ))}
          </ul>
        </div>
      )}
    </section>
  );
}

async function NotificationsData() {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <SignInRequired />;

  let prefs: NotificationPreferences;
  let feed: NotificationFeed | null = null;
  try {
    const res = await getNotificationPreferences(token);
    prefs = res.data;
    // The recent feed is nice-to-have context; a failure there should not block
    // the preference controls.
    feed = await getNotificationFeed(token)
      .then((r) => r.data)
      .catch(() => null);
  } catch (e) {
    return <ApiDown message={e instanceof ApiError ? e.message : "The notifications service could not be reached."} />;
  }

  return (
    <div className="flex flex-col gap-10">
      <PreferencesForm initial={prefs} />
      <DeviceSection />
      <FeedList feed={feed} />
    </div>
  );
}

export default function NotificationSettings() {
  return (
    <main id="main" className="mx-auto flex w-full max-w-4xl flex-1 flex-col gap-8 px-6 py-16">
      <header className="flex flex-col gap-3">
        <nav aria-label="Breadcrumb">
          <Link
            href="/app"
            className="text-sm text-muted underline-offset-4 transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
          >
            ← Back to app
          </Link>
        </nav>
        <p className="text-sm uppercase tracking-widest text-muted">Settings</p>
        <h1 className="text-4xl font-extrabold leading-tight sm:text-5xl">
          Notifications<span className="text-lime">.</span>
        </h1>
        <p className="max-w-2xl text-lg text-muted">
          Decide which updates can reach you, keep nights quiet, and see what RepSense has actually sent.
        </p>
      </header>

      <Suspense fallback={<Loading />}>
        <NotificationsData />
      </Suspense>
    </main>
  );
}
