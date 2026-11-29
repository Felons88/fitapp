import { Suspense } from "react";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { ApiError, listWeeklyReports, type WeeklyReport } from "@/lib/api";
import { ApiDown, LoadingCards, SignInRequired } from "../_components/data-states";
import { GenerateReportButton } from "./generate-button";

export const metadata: Metadata = {
  title: "Reports",
  description: "Weekly training reports computed from your logged sessions.",
};

const SESSION_COOKIE = "session";

const cardClass = "rounded-2xl border border-white/10 bg-surface/70 p-5";

/** YYYY-MM-DD week start → readable date, pinned to UTC so it never rolls back a day. */
function formatWeekStart(weekStart: string): string {
  return new Date(`${weekStart}T00:00:00Z`).toLocaleDateString("en-GB", {
    day: "numeric",
    month: "long",
    year: "numeric",
    timeZone: "UTC",
  });
}

function MetricChip({ label, value, unit }: { label: string; value: number; unit?: string }) {
  return (
    <div className="rounded-xl border border-white/10 bg-background/40 px-3 py-2">
      <p className="text-[10px] font-bold uppercase tracking-widest text-muted">{label}</p>
      <p className="text-lg font-extrabold tabular-nums">
        {value.toLocaleString()}
        {unit ? <span className="ml-0.5 text-xs font-bold text-muted">{unit}</span> : null}
      </p>
    </div>
  );
}

function ReportCard({ report }: { report: WeeklyReport }) {
  const m = report.metrics;
  return (
    <section aria-labelledby={`report-${report.week_start}`} className={cardClass}>
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <h2 id={`report-${report.week_start}`} className="text-sm font-extrabold">
          Week of {formatWeekStart(report.week_start)}
        </h2>
        <div className="flex items-center gap-2 text-xs text-muted">
          <span
            className={`rounded-full px-2.5 py-0.5 font-bold ${
              report.source === "ai_assisted" ? "bg-lime/15 text-lime" : "bg-white/10 text-muted"
            }`}
          >
            {report.source === "ai_assisted" ? "AI-assisted" : "Deterministic"}
          </span>
          <span>generated {new Date(report.generated_at).toLocaleDateString()}</span>
        </div>
      </div>

      <div className="mt-4 grid grid-cols-2 gap-2 sm:grid-cols-3 lg:grid-cols-6" aria-label="Week metrics">
        <MetricChip label="Workouts" value={m.workouts} />
        <MetricChip label="Sets" value={m.sets} />
        <MetricChip label="Reps" value={m.reps} />
        <MetricChip label="Volume" value={Math.round(m.volume_kg)} unit="kg" />
        <MetricChip label="Streak" value={m.streak_weeks} unit={m.streak_weeks === 1 ? "wk" : "wks"} />
        <MetricChip label="New PRs" value={m.pr_count} />
      </div>

      {m.top_exercises.length > 0 && (
        <div className="mt-4">
          <h3 className="text-xs font-bold uppercase tracking-widest text-muted">Top exercises</h3>
          <ul className="mt-2 divide-y divide-white/5">
            {m.top_exercises.map((e) => (
              <li key={e.exercise_id} className="flex items-baseline justify-between gap-4 py-2 text-sm">
                <span className="min-w-0 truncate font-bold">{e.name}</span>
                <span className="shrink-0 tabular-nums text-muted">
                  {e.sets} {e.sets === 1 ? "set" : "sets"} · {e.reps} reps · {Math.round(e.volume_kg)} kg
                </span>
              </li>
            ))}
          </ul>
        </div>
      )}

      {report.narrative !== null ? (
        <div className="mt-4 rounded-xl border border-lime/20 bg-lime/5 px-4 py-3">
          <h3 className="text-xs font-bold uppercase tracking-widest text-lime">Coach narrative</h3>
          <p className="mt-1 whitespace-pre-line text-sm">{report.narrative}</p>
          <p className="mt-2 text-xs text-muted">AI-generated summary — use it as context, not instruction.</p>
        </div>
      ) : (
        <p className="mt-4 rounded-xl border border-white/10 bg-background/40 px-4 py-3 text-xs text-muted">
          Narrative not available — this report was generated deterministically from your logged sets, so it shows
          metrics only.
        </p>
      )}
    </section>
  );
}

async function ReportsData() {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <SignInRequired />;

  let reports: WeeklyReport[];
  try {
    reports = (await listWeeklyReports(token)).data;
  } catch (e) {
    if (e instanceof ApiError && e.status === 401) return <SignInRequired />;
    return <ApiDown message={e instanceof ApiError ? e.message : "The RepSense service could not be reached."} />;
  }

  if (reports.length === 0) {
    return (
      <section className={cardClass}>
        <h2 className="text-sm font-extrabold">No reports yet</h2>
        <p className="mt-2 text-sm text-muted">
          No reports yet — they generate weekly once you log workouts. You can also build last week&apos;s report now:
        </p>
        <div className="mt-4">
          <GenerateReportButton />
        </div>
      </section>
    );
  }

  return (
    <div className="flex flex-col gap-4">
      {reports.map((r) => (
        <ReportCard key={r.id} report={r} />
      ))}
    </div>
  );
}

export default function ReportsPage() {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <h1 className="text-2xl font-extrabold sm:text-3xl">
          Reports<span className="text-lime">.</span>
        </h1>
        <p className="mt-1 text-sm text-muted">
          Weekly rollups computed from your logged sessions — nothing here is estimated or sampled.
        </p>
      </header>

      <Suspense fallback={<LoadingCards count={3} label="Loading reports" />}>
        <ReportsData />
      </Suspense>
    </div>
  );
}
