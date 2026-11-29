import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { ApiError, getEntitlement, type Entitlement } from "@/lib/api";
import {
  getHydrationDay,
  getNutritionDay,
  getStreak,
  listWorkouts,
  localDateYmd,
  sessionsThisWeek,
  type HydrationDay,
  type NutritionDay,
  type Streak,
  type WorkoutSummary,
} from "@/lib/data";
import { ApiDown, CardError, LoadingCards, SignInRequired } from "./_components/data-states";

export const metadata: Metadata = {
  title: "Dashboard",
  description: "This week's training at a glance.",
};

const SESSION_COOKIE = "session";

/** Settles a fetch into a tagged result so one failing endpoint can't sink the page. */
const settled = <T,>(p: Promise<T>) => p.then((v) => ({ ok: true as const, v })).catch((e: unknown) => ({ ok: false as const, e }));

const cardClass = "rounded-2xl border border-white/10 bg-surface/70 p-5";
const statClass = "mt-1 text-3xl font-extrabold tabular-nums";

function StatCard({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <section aria-label={label} className={cardClass}>
      <h2 className="text-xs font-bold uppercase tracking-widest text-muted">{label}</h2>
      {children}
    </section>
  );
}

async function DashboardData() {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <SignInRequired />;

  const today = localDateYmd();
  const [workouts, streak, nutrition, hydration, entitlement] = await Promise.all([
    settled(listWorkouts(token).then((r) => r.data)),
    settled(getStreak(token).then((r) => r.data)),
    settled(getNutritionDay(token, today).then((r) => r.data)),
    settled(getHydrationDay(token, today).then((r) => r.data)),
    settled(getEntitlement(token).then((r) => r.data)),
  ]);

  // Every call failed → the API is unreachable (or the session was rejected).
  if ([workouts, streak, nutrition, hydration, entitlement].every((r) => !r.ok)) {
    const first = workouts.ok ? null : workouts.e;
    if (first instanceof ApiError && first.status === 401) return <SignInRequired />;
    return <ApiDown message={first instanceof ApiError ? first.message : "The RepSense service could not be reached."} />;
  }

  const w: WorkoutSummary[] | null = workouts.ok ? workouts.v : null;
  const s: Streak | null = streak.ok ? streak.v : null;
  const n: NutritionDay | null = nutrition.ok ? nutrition.v : null;
  const h: HydrationDay | null = hydration.ok ? hydration.v : null;
  const e: Entitlement | null = entitlement.ok ? entitlement.v : null;

  return (
    <div className="flex flex-col gap-4">
      <div className="grid grid-cols-2 gap-4 lg:grid-cols-4">
        <StatCard label="Sessions this week">
          {w ? (
            <p className={statClass}>{sessionsThisWeek(w)}</p>
          ) : (
            <CardError />
          )}
        </StatCard>

        <StatCard label="Current streak">
          {s ? (
            <p className={statClass}>
              {s.streakWeeks} <span className="text-base font-bold text-muted">{s.streakWeeks === 1 ? "week" : "weeks"}</span>
            </p>
          ) : (
            <CardError />
          )}
        </StatCard>

        <StatCard label="Protein today">
          {n ? (
            <p className={statClass}>
              {Math.round(n.totals.protein_g)} <span className="text-base font-bold text-muted">g</span>
            </p>
          ) : (
            <CardError />
          )}
        </StatCard>

        <StatCard label="Water today">
          {h ? (
            <p className={statClass}>
              {h.total_ml} <span className="text-base font-bold text-muted">ml</span>
            </p>
          ) : (
            <CardError />
          )}
        </StatCard>
      </div>

      <div className="grid grid-cols-1 gap-4 lg:grid-cols-3">
        <section aria-labelledby="recent-workouts" className={`${cardClass} lg:col-span-2`}>
          <div className="flex items-baseline justify-between gap-4">
            <h2 id="recent-workouts" className="text-xs font-bold uppercase tracking-widest text-muted">
              Recent workouts
            </h2>
            <Link href="/app/workouts" className="text-xs font-bold text-lime underline-offset-4 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime">
              View all
            </Link>
          </div>
          {w === null ? (
            <CardError />
          ) : w.length === 0 ? (
            <p className="mt-3 text-sm text-muted">No workouts logged yet — your recent sessions will appear here.</p>
          ) : (
            <ul className="mt-3 divide-y divide-white/5">
              {w.slice(0, 5).map((workout) => (
                <li key={workout.id} className="flex items-baseline justify-between gap-4 py-2.5">
                  <div className="min-w-0">
                    <p className="truncate text-sm font-bold">{workout.title}</p>
                    <p className="text-xs text-muted">{new Date(workout.started_at).toLocaleString()}</p>
                  </div>
                  <span
                    className={`shrink-0 rounded-full px-2.5 py-0.5 text-xs font-bold ${
                      workout.status === "completed" ? "bg-lime/15 text-lime" : "bg-white/10 text-muted"
                    }`}
                  >
                    {workout.status}
                  </span>
                </li>
              ))}
            </ul>
          )}
        </section>

        <section aria-labelledby="plan-tier" className={cardClass}>
          <h2 id="plan-tier" className="text-xs font-bold uppercase tracking-widest text-muted">
            Plan
          </h2>
          {e ? (
            <div className="mt-3">
              <span className="inline-block rounded-full border border-lime/40 bg-lime/10 px-3 py-1 text-sm font-black text-lime">
                {e.tier}
              </span>
              <p className="mt-3 text-xs text-muted">
                {e.expires_at ? `Renews ${new Date(e.expires_at).toLocaleDateString()}` : "No expiry"} · period {e.period}
              </p>
              {n?.target ? (
                <p className="mt-2 text-xs text-muted">
                  Today: {n.totals.kcal} / {n.target.kcal} kcal
                </p>
              ) : null}
            </div>
          ) : (
            <CardError />
          )}
        </section>
      </div>
    </div>
  );
}

export default function DashboardPage() {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <h1 className="text-2xl font-extrabold sm:text-3xl">
          Dashboard<span className="text-lime">.</span>
        </h1>
        <p className="mt-1 text-sm text-muted">This week at a glance — everything below is your real logged data.</p>
      </header>

      <Suspense fallback={<LoadingCards label="Loading dashboard" />}>
        <DashboardData />
      </Suspense>
    </div>
  );
}
