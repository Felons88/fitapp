import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { ApiError } from "@/lib/api";
import { isWorkoutStatus, listWorkouts, WORKOUT_STATUSES, type WorkoutStatus } from "@/lib/data";
import { ApiDown, LoadingCards, SignInRequired } from "../_components/data-states";
import { WorkoutTable } from "./workout-table";
import { PlansSection } from "./plans-section";

export const metadata: Metadata = {
  title: "Workouts",
  description: "Your logged training sessions.",
};

const SESSION_COOKIE = "session";
const PAGE_SIZE = 10;
/** The API returns the latest 100 sessions; we page over the newest 50. */
const PAGEABLE = 50;

type SearchParams = Promise<Record<string, string | string[] | undefined>>;

const filterLink =
  "rounded-full px-3 py-1 text-xs font-bold transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime";

function first(v: string | string[] | undefined): string | undefined {
  return Array.isArray(v) ? v[0] : v;
}

async function WorkoutsData({ searchParams }: { searchParams: SearchParams }) {
  const sp = await searchParams;
  const rawStatus = first(sp.status);
  const status = isWorkoutStatus(rawStatus) ? rawStatus : undefined;
  const page = Math.max(1, Math.trunc(Number(first(sp.page) ?? "1")) || 1);

  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <SignInRequired />;

  let all: Awaited<ReturnType<typeof listWorkouts>>["data"];
  try {
    all = (await listWorkouts(token)).data;
  } catch (e) {
    if (e instanceof ApiError && e.status === 401) return <SignInRequired />;
    return <ApiDown message={e instanceof ApiError ? e.message : "The RepSense service could not be reached."} />;
  }

  const filtered = (status ? all.filter((w) => w.status === status) : all).slice(0, PAGEABLE);
  const pageCount = Math.max(1, Math.ceil(filtered.length / PAGE_SIZE));
  const current = Math.min(page, pageCount);
  const slice = filtered.slice((current - 1) * PAGE_SIZE, current * PAGE_SIZE);

  const href = (s: WorkoutStatus | undefined, p: number) => {
    const q = new URLSearchParams();
    if (s) q.set("status", s);
    if (p > 1) q.set("page", String(p));
    const qs = q.toString();
    return `/app/workouts${qs ? `?${qs}` : ""}`;
  };

  return (
    <div className="flex flex-col gap-4">
      <nav aria-label="Filter by status" className="flex flex-wrap gap-2">
        <Link href={href(undefined, 1)} aria-current={!status ? "true" : undefined}
          className={`${filterLink} ${!status ? "bg-lime text-background" : "border border-white/15 text-muted hover:text-foreground"}`}>
          All
        </Link>
        {WORKOUT_STATUSES.map((s) => (
          <Link key={s} href={href(s, 1)} aria-current={status === s ? "true" : undefined}
            className={`${filterLink} ${status === s ? "bg-lime text-background" : "border border-white/15 text-muted hover:text-foreground"}`}>
            {s}
          </Link>
        ))}
      </nav>

      <section className="rounded-2xl border border-white/10 bg-surface/70 p-5">
        {slice.length === 0 ? (
          <p className="text-sm text-muted">
            {status ? `No ${status} workouts found.` : "No workouts logged yet — sessions you record will appear here."}
          </p>
        ) : (
          <WorkoutTable workouts={slice} />
        )}
      </section>

      {pageCount > 1 && (
        <nav aria-label="Pagination" className="flex items-center justify-between">
          <Link
            href={href(status, current - 1)}
            aria-disabled={current <= 1}
            className={`rounded-lg px-3 py-1.5 text-sm font-bold focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime ${
              current <= 1 ? "pointer-events-none text-muted/40" : "border border-white/15 text-muted hover:text-foreground"
            }`}
          >
            ← Newer
          </Link>
          <p className="text-xs text-muted">
            Page {current} of {pageCount} · {filtered.length} session{filtered.length === 1 ? "" : "s"}
            {all.length > PAGEABLE ? " (latest 50 shown)" : ""}
          </p>
          <Link
            href={href(status, current + 1)}
            aria-disabled={current >= pageCount}
            className={`rounded-lg px-3 py-1.5 text-sm font-bold focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime ${
              current >= pageCount ? "pointer-events-none text-muted/40" : "border border-white/15 text-muted hover:text-foreground"
            }`}
          >
            Older →
          </Link>
        </nav>
      )}
    </div>
  );
}

export default function WorkoutsPage({ searchParams }: PageProps<"/app/workouts">) {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <h1 className="text-2xl font-extrabold sm:text-3xl">
          Workouts<span className="text-lime">.</span>
        </h1>
        <p className="mt-1 text-sm text-muted">Every session you&apos;ve logged. Expand a row to see its confirmed sets.</p>
      </header>

      <Suspense fallback={<LoadingCards count={3} label="Loading workouts" />}>
        <WorkoutsData searchParams={searchParams} />
      </Suspense>

      <Suspense fallback={<LoadingCards count={1} label="Loading plans" />}>
        <PlansSection />
      </Suspense>
    </div>
  );
}
