import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import {
  ApiError,
  getTrainerClientSummary,
  isTrainerAccessDenied,
  isUuid,
  type TrainerClientSummary,
} from "@/lib/api";
import { TrainerAccessRequired, TrainerApiDown, TrainerLoading } from "../../_components/states";

export const metadata: Metadata = {
  title: "Client summary",
  description: "Aggregate client activity: workouts in the last 30 days, last active date and current streak.",
};

const SESSION_COOKIE = "session";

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

function SummaryView({ summary }: { summary: TrainerClientSummary }) {
  return (
    <div className="flex flex-col gap-6">
      <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
        <StatCard label="Workouts, last 30 days">
          <p className={statClass}>{summary.workouts_30d}</p>
        </StatCard>
        <StatCard label="Last active">
          {summary.last_active_at ? (
            <p className="mt-1 text-lg font-extrabold">{new Date(summary.last_active_at).toLocaleString()}</p>
          ) : (
            <p className="mt-1 text-sm text-muted">No logged workouts on record.</p>
          )}
        </StatCard>
        <StatCard label="Current streak">
          <p className={statClass}>
            {summary.current_streak_days}{" "}
            <span className="text-base font-bold text-muted">{summary.current_streak_days === 1 ? "day" : "days"}</span>
          </p>
        </StatCard>
      </div>

      {summary.share_details ? (
        <section aria-labelledby="recent-sessions" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
          <h2 id="recent-sessions" className="text-xl font-bold">
            Recent sessions
          </h2>
          <p className="mt-1 text-sm text-muted">
            The client enabled detail sharing — the API returns their ten most recent sessions.
          </p>
          {summary.recent_sessions.length === 0 ? (
            <p className="mt-3 text-sm text-muted">No sessions returned for this client.</p>
          ) : (
            <ul className="mt-3 divide-y divide-white/5">
              {summary.recent_sessions.map((s) => (
                <li key={s.id} className="flex items-baseline justify-between gap-4 py-2.5">
                  <div className="min-w-0">
                    <p className="truncate text-sm font-bold">{s.title}</p>
                    <p className="text-xs text-muted">
                      {new Date(s.started_at).toLocaleString()}
                      {s.ended_at ? ` — ended ${new Date(s.ended_at).toLocaleString()}` : " — in progress"}
                    </p>
                  </div>
                  <span className="shrink-0 rounded-full bg-white/10 px-2.5 py-0.5 text-xs font-bold text-muted">
                    {s.status}
                  </span>
                </li>
              ))}
            </ul>
          )}
        </section>
      ) : (
        <section aria-labelledby="counts-only" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
          <h2 id="counts-only" className="text-xl font-bold">
            Counts only
          </h2>
          <p className="mt-2 text-sm text-muted">
            Client shares counts only — detail sharing is off. Per-session titles, times and statuses stay hidden until
            the client enables detail sharing from their own account; the figures above are the full extent of what the
            API returns for this link.
          </p>
        </section>
      )}

      <p className="text-xs text-muted">
        Trainer access is scoped to activity data. Progress photos and body measurements have no access path and are
        never shown here, regardless of the client&apos;s sharing choice.
      </p>
    </div>
  );
}

async function SummaryData({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!isUuid(id)) {
    return <TrainerApiDown message={`“${id}” is not a valid link id — trainer link ids are UUIDs.`} />;
  }

  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <TrainerAccessRequired />;

  let summary: TrainerClientSummary;
  try {
    summary = (await getTrainerClientSummary(token, id)).data;
  } catch (e) {
    if (isTrainerAccessDenied(e)) {
      // 401/403/404: missing session, not the link's trainer, link not active, or no such link.
      return <TrainerAccessRequired detail={e instanceof ApiError ? `${e.status} ${e.code}` : undefined} />;
    }
    return <TrainerApiDown message={e instanceof ApiError ? e.message : "The trainer service could not be reached."} />;
  }
  return <SummaryView summary={summary} />;
}

export default function TrainerClientSummaryPage({ params }: PageProps<"/trainer/clients/[id]">) {
  return (
    <div className="flex flex-col gap-6">
      <header className="flex flex-col gap-3">
        <nav aria-label="Breadcrumb">
          <Link
            href="/trainer"
            className="text-sm text-muted underline-offset-4 transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
          >
            ← Clients
          </Link>
        </nav>
        <h1 className="text-3xl font-extrabold sm:text-4xl">
          Client summary<span className="text-lime">.</span>
        </h1>
        <p className="max-w-2xl text-sm text-muted">
          Aggregate activity for an active link, fetched live from the trainer API — nothing is sampled or projected.
        </p>
      </header>

      <Suspense fallback={<TrainerLoading label="Loading client summary" />}>
        <SummaryData params={params} />
      </Suspense>
    </div>
  );
}
