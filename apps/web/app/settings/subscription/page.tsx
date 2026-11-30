import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { ApiError, getEntitlement, type Entitlement } from "@/lib/api";
import { formatMeterLimit, formatMinutes, formatSeconds, METERS, MONTHLY_LIMITS, type TierId } from "@/lib/pricing";

export const metadata: Metadata = {
  title: "Subscription",
  description: "See your RepSense plan tier and how much of each limit you have used this period.",
};

const SESSION_COOKIE = "session";

/** Canonical meter keys from the `tier_limits` seed; unknown meters fall back to a humanized key. */
const METER_LABELS: Record<string, string> = {
  voice_seconds: "Cloud voice coaching",
  coach_text_turns: "AI coach text turns",
  food_photo_requests: "Food photo analyses",
  video_review_minutes: "AI video form review",
  equipment_scans: "Equipment scans",
};

function meterLabel(key: string): string {
  return METER_LABELS[key] ?? key.replace(/_/g, " ").replace(/^\w/, (c) => c.toUpperCase());
}

/** Formats a usage amount: durations for `*_seconds` / `*_minutes` meters, plain counts otherwise. */
function formatMeterAmount(meter: string, amount: number): string {
  if (meter.endsWith("_seconds")) return formatSeconds(amount);
  if (meter.endsWith("_minutes")) return formatMinutes(amount);
  return amount.toLocaleString();
}

function SignInRequired() {
  return (
    <section aria-labelledby="signed-out" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
      <h2 id="signed-out" className="text-xl font-bold">
        Sign in required
      </h2>
      <p className="mt-2 text-sm text-muted">
        Your plan and usage are attached to your account, so this page needs an active session. There is no public sign-in flow in
        this alpha yet — if you reached this page, your session has expired or was never created. Use the app to sign in, then
        return here.
      </p>
    </section>
  );
}

function ApiDown({ message }: { message: string }) {
  return (
    <section role="alert" className="rounded-2xl border border-red-400/30 bg-red-400/10 p-6">
      <h2 className="text-xl font-bold text-red-300">Subscription service unavailable</h2>
      <p className="mt-2 text-sm text-red-200">{message}</p>
      <p className="mt-2 text-sm text-muted">Your plan is unchanged. Reload the page to try again.</p>
    </section>
  );
}

function Loading() {
  return (
    <div className="flex flex-col gap-4" aria-busy="true" aria-label="Loading subscription details">
      {[0, 1].map((i) => (
        <div key={i} className="h-32 animate-pulse rounded-2xl border border-white/10 bg-surface/40" />
      ))}
    </div>
  );
}

function Meter({ name, used, limit, period }: { name: string; used: number; limit: number | undefined; period: string }) {
  const unlimited = limit === undefined || limit <= 0;
  const pct = unlimited ? 0 : Math.min(100, Math.round((used / limit) * 100));
  const nearCap = !unlimited && pct >= 90;
  return (
    <li className="rounded-2xl border border-white/10 bg-surface/70 p-5">
      <div className="flex items-baseline justify-between gap-4">
        <h3 className="font-bold">{meterLabel(name)}</h3>
        <p className={`text-sm font-mono ${nearCap ? "text-yellow-300" : "text-muted"}`}>
          {formatMeterAmount(name, used)} / {unlimited ? "∞" : formatMeterAmount(name, limit)}
        </p>
      </div>
      {unlimited ? (
        <p className="mt-2 text-xs text-muted/70">Unlimited on your current plan{period ? ` (${period})` : ""}.</p>
      ) : (
        <>
          <div
            role="progressbar"
            aria-label={`${meterLabel(name)} usage`}
            aria-valuenow={used}
            aria-valuemin={0}
            aria-valuemax={limit}
            className="mt-3 h-2 overflow-hidden rounded-full bg-background"
          >
            <div className={`h-full rounded-full ${nearCap ? "bg-yellow-300" : "bg-lime"}`} style={{ width: `${pct}%` }} />
          </div>
          <p className="mt-2 text-xs text-muted/70">
            {pct}% used{period ? ` this ${period}` : ""}
            {nearCap ? " — close to your limit" : ""}.
          </p>
        </>
      )}
    </li>
  );
}

const TIER_ORDER = Object.keys(MONTHLY_LIMITS) as TierId[];

function PlanCard({ entitlement }: { entitlement: Entitlement }) {
  const meterKeys = Array.from(new Set([...Object.keys(entitlement.limits ?? {}), ...Object.keys(entitlement.used ?? {})])).sort();
  const currentTier = TIER_ORDER.find((t) => t === entitlement.tier.toLowerCase());
  return (
    <div className="flex flex-col gap-10">
      <section aria-labelledby="plan-heading" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
        <div className="flex flex-wrap items-baseline justify-between gap-3">
          <h2 id="plan-heading" className="text-xl font-bold">
            Your plan
          </h2>
          <p className="rounded-full border border-lime/40 bg-lime/10 px-4 py-1 text-sm font-bold capitalize text-lime">
            {entitlement.tier}
          </p>
        </div>
        <dl className="mt-4 grid gap-2 text-sm text-muted sm:grid-cols-2">
          <div className="flex gap-2">
            <dt className="font-bold text-foreground">Source</dt>
            <dd>{entitlement.source}</dd>
          </div>
          {entitlement.period && (
            <div className="flex gap-2">
              <dt className="font-bold text-foreground">Billing period</dt>
              <dd className="capitalize">{entitlement.period}</dd>
            </div>
          )}
          <div className="flex gap-2">
            <dt className="font-bold text-foreground">Renews</dt>
            <dd>{entitlement.expires_at ? new Date(entitlement.expires_at).toLocaleDateString() : "No expiry recorded"}</dd>
          </div>
        </dl>
      </section>

      <section aria-labelledby="usage-heading" className="flex flex-col gap-4">
        <div>
          <h2 id="usage-heading" className="text-xl font-bold">
            Usage this {entitlement.period || "period"}
          </h2>
          <p className="mt-1 text-sm text-muted">How much of each plan limit you have used so far.</p>
        </div>
        {meterKeys.length === 0 ? (
          <p className="rounded-2xl border border-white/10 bg-surface/70 p-5 text-sm text-muted">
            No usage meters reported for your plan yet.
          </p>
        ) : (
          <ul className="grid gap-3 sm:grid-cols-2">
            {meterKeys.map((key) => (
              <Meter key={key} name={key} used={entitlement.used?.[key] ?? 0} limit={entitlement.limits?.[key]} period={entitlement.period} />
            ))}
          </ul>
        )}
      </section>

      <section aria-labelledby="tiers-heading" className="flex flex-col gap-4">
        <div>
          <h2 id="tiers-heading" className="text-xl font-bold">
            Plan limits by tier
          </h2>
          <p className="mt-1 text-sm text-muted">
            The proposed monthly limits each tier carries in the metering seed — allowances reset each calendar month (UTC).
            Your account&apos;s enforced limits are the ones in the usage meters above; the seed values here may be overridden
            per account.
          </p>
        </div>
        <div className="overflow-x-auto rounded-2xl border border-white/10 bg-surface/70">
          <table className="w-full min-w-xl text-sm">
            <thead>
              <tr className="border-b border-white/10 text-left text-xs uppercase tracking-widest text-muted">
                <th scope="col" className="px-5 py-3 font-medium">
                  Monthly limit
                </th>
                {TIER_ORDER.map((tier) => (
                  <th key={tier} scope="col" className="px-5 py-3 font-medium capitalize">
                    {tier}
                    {tier === currentTier && (
                      <span className="ml-2 rounded-full bg-lime/15 px-2 py-0.5 text-[10px] font-bold normal-case tracking-normal text-lime">
                        Your plan
                      </span>
                    )}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {METERS.map((meter) => (
                <tr key={meter} className="border-t border-white/5">
                  <th scope="row" className="px-5 py-3 text-left font-bold">
                    {meterLabel(meter)}
                  </th>
                  {TIER_ORDER.map((tier) => (
                    <td key={tier} className={`px-5 py-3 tabular-nums ${tier === currentTier ? "font-bold text-lime" : "text-muted"}`}>
                      {formatMeterLimit(meter, MONTHLY_LIMITS[tier][meter])}
                    </td>
                  ))}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      <section aria-labelledby="billing-heading" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
        <h2 id="billing-heading" className="text-xl font-bold">
          Billing
        </h2>
        <p className="mt-1 text-sm text-muted">
          Billing management requires the app stores or Stripe — neither is connected yet in this alpha. There is no checkout, so
          plan changes, payment methods and invoices cannot be managed from the web app right now.
        </p>
        <div className="mt-4 flex flex-wrap items-center gap-3">
          <button
            type="button"
            disabled
            aria-describedby="manage-disabled-reason"
            className="rounded-2xl bg-lime px-5 py-2.5 text-sm font-bold text-background disabled:cursor-not-allowed disabled:opacity-40"
          >
            Manage subscription
          </button>
          <p id="manage-disabled-reason" className="text-xs text-muted">
            Disabled — no billing provider is connected yet.
          </p>
        </div>
      </section>
    </div>
  );
}

async function SubscriptionData() {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <SignInRequired />;

  let entitlement: Entitlement;
  try {
    entitlement = (await getEntitlement(token)).data;
  } catch (e) {
    return <ApiDown message={e instanceof ApiError ? e.message : "The subscription service could not be reached."} />;
  }

  return <PlanCard entitlement={entitlement} />;
}

export default function SubscriptionSettings() {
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
          Subscription<span className="text-lime">.</span>
        </h1>
        <p className="max-w-2xl text-lg text-muted">
          Your current plan, what you have used this period, and where billing will live once it is connected.
        </p>
      </header>

      <Suspense fallback={<Loading />}>
        <SubscriptionData />
      </Suspense>
    </main>
  );
}
