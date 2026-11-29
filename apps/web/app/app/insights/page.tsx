import { Suspense } from "react";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import {
  ApiError,
  getRecoveryCheckin,
  getRecoveryMap,
  listExercises,
  type ExerciseSummary,
  type MuscleEstimate,
  type RecoveryCheckin,
  type RecoveryMap,
} from "@/lib/api";
import { getProgress, getStreak, localDateYmd, type PersonalRecord, type Streak, type StreakWeek } from "@/lib/data";
import { ApiDown, CardError, LoadingCards, SignInRequired } from "../_components/data-states";
import { CheckinForm } from "./checkin-form";
import { SuggestionCard } from "./suggestion-card";

export const metadata: Metadata = {
  title: "Insights",
  description: "Readiness, recovery, records and progression signals from your logged training.",
};

const SESSION_COOKIE = "session";

const settled = <T,>(p: Promise<T>) => p.then((v) => ({ ok: true as const, v })).catch((e: unknown) => ({ ok: false as const, e }));

const cardClass = "rounded-2xl border border-white/10 bg-surface/70 p-5";

/** Same one-cell-per-week streak grid style as the Progress page (F42). */
function StreakGrid({ weeks }: { weeks: StreakWeek[] }) {
  const chronological = [...weeks].reverse();
  return (
    <ol className="mt-4 grid grid-cols-6 gap-2 sm:grid-cols-12" aria-label="Training weeks, oldest to newest">
      {chronological.map((w, i) => {
        const isCurrent = i === chronological.length - 1;
        const state = w.excused ? "excused" : w.met ? "met" : isCurrent ? "in progress" : "missed";
        const classes = w.excused
          ? "border-white/20 bg-white/5"
          : w.met
            ? "border-lime/40 bg-lime/80"
            : isCurrent
              ? "border-dashed border-lime/50 bg-lime/10"
              : "border-white/10 bg-background";
        return (
          <li
            key={w.weekStart}
            title={`Week of ${w.weekStart}: ${w.completedDays}/${w.target} days — ${state}`}
            aria-label={`Week of ${w.weekStart}: ${w.completedDays} of ${w.target} days, ${state}`}
            className={`aspect-square rounded-lg border ${classes}`}
          >
            <span className="sr-only">{`${w.weekStart}: ${w.completedDays}/${w.target} ${state}`}</span>
          </li>
        );
      })}
    </ol>
  );
}

const STATUS_CHIP: Record<MuscleEstimate["status"], string> = {
  recovered: "border-lime/40 bg-lime/10 text-lime",
  recovering: "border-yellow-400/40 bg-yellow-400/10 text-yellow-300",
  fatigued: "border-red-400/40 bg-red-400/10 text-red-300",
};

/** F37 per-muscle readiness chips — estimates, so `basis` and the disclaimer are always shown. */
function MuscleChips({ muscles }: { muscles: MuscleEstimate[] }) {
  if (muscles.length === 0) {
    return <p className="mt-3 text-sm text-muted">No muscle data yet — log a few sessions first.</p>;
  }
  return (
    <ul className="mt-3 flex flex-wrap gap-2">
      {muscles.map((m) => (
        <li
          key={m.muscle}
          title={`${m.muscle}: ${m.status} — ${m.basis}`}
          className={`rounded-xl border px-3 py-1.5 text-xs font-bold ${STATUS_CHIP[m.status]}`}
        >
          {m.muscle} <span className="tabular-nums">{m.score}</span>
          <span className="sr-only"> ({m.status}, based on {m.basis})</span>
        </li>
      ))}
    </ul>
  );
}

function RecordsTable({ records, names }: { records: PersonalRecord[]; names: Map<string, string> }) {
  if (records.length === 0) {
    return <p className="mt-3 text-sm text-muted">No personal records yet — they appear once you log weighted sets.</p>;
  }
  return (
    <table className="mt-3 w-full text-sm">
      <thead>
        <tr className="border-b border-white/10 text-left text-xs uppercase tracking-widest text-muted">
          <th scope="col" className="py-2 pr-4 font-medium">Exercise</th>
          <th scope="col" className="py-2 pr-4 font-medium">Best weight</th>
          <th scope="col" className="py-2 pr-4 font-medium">Best e1RM</th>
          <th scope="col" className="py-2 pr-4 font-medium">Best set volume</th>
          <th scope="col" className="py-2 font-medium">Achieved</th>
        </tr>
      </thead>
      <tbody>
        {records.map((r) => (
          <tr key={r.exercise_id} className="border-b border-white/5">
            <td className="max-w-40 truncate py-2 pr-4 font-bold" title={names.get(r.exercise_id) ?? r.exercise_id}>
              {names.get(r.exercise_id) ?? r.exercise_id.slice(0, 8)}
            </td>
            <td className="py-2 pr-4 tabular-nums">{r.best_weight_kg} kg</td>
            <td className="py-2 pr-4 tabular-nums">{r.best_e1rm_kg === null ? "—" : `${r.best_e1rm_kg.toFixed(1)} kg est.`}</td>
            <td className="py-2 pr-4 tabular-nums">{Math.round(r.best_set_volume_kg)} kg</td>
            <td className="py-2 text-muted">{new Date(r.achieved_at).toLocaleDateString()}</td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}

async function InsightsData() {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <SignInRequired />;

  const today = localDateYmd();
  const [progress, recovery, checkin, streak, exercises] = await Promise.all([
    settled(getProgress(token, 12).then((r) => r.data)),
    settled(getRecoveryMap(token).then((r) => r.data)),
    settled(getRecoveryCheckin(token, today).then((r) => r.data)),
    settled(getStreak(token).then((r) => r.data)),
    settled(listExercises(token).then((r) => r.data)),
  ]);

  const results = [progress, recovery, streak];
  if (results.every((r) => !r.ok)) {
    const firstErr = (results.find((r) => !r.ok) as { e: unknown } | undefined)?.e;
    if (firstErr instanceof ApiError && firstErr.status === 401) return <SignInRequired />;
    return <ApiDown message={firstErr instanceof ApiError ? firstErr.message : "The RepSense service could not be reached."} />;
  }

  const ex: ExerciseSummary[] = exercises.ok ? exercises.v : [];
  const names = new Map<string, string>(ex.map((e) => [e.id, e.name]));
  const s: Streak | null = streak.ok ? streak.v : null;
  const rec: RecoveryMap | null = recovery.ok ? recovery.v : null;
  const records = progress.ok ? progress.v.records : null;
  // A 404 on the check-in read just means "not checked in today" — not an error.
  const ci: RecoveryCheckin | null = checkin.ok ? checkin.v : null;
  const checkinFailed = !checkin.ok && !(checkin.e instanceof ApiError && checkin.e.status === 404);

  return (
    <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
      <section aria-labelledby="checkin-heading" className={cardClass}>
        <h2 id="checkin-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          Today&apos;s readiness check-in — {today}
        </h2>
        {checkinFailed ? <CardError /> : <CheckinForm today={today} existing={ci} />}
      </section>

      <section aria-labelledby="recovery-heading" className={cardClass}>
        <h2 id="recovery-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          Muscle recovery map — last 7 days
        </h2>
        {rec ? (
          <>
            <MuscleChips muscles={rec.muscles} />
            <p className="mt-3 text-xs text-muted">{rec.disclaimer}</p>
          </>
        ) : (
          <CardError />
        )}
      </section>

      <section aria-labelledby="streak-heading" className={cardClass}>
        <div className="flex items-baseline justify-between gap-4">
          <h2 id="streak-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
            Consistency — last 12 weeks
          </h2>
          {s && <p className="text-sm font-extrabold text-lime">{s.streakWeeks} wk streak</p>}
        </div>
        {s ? (
          <>
            <StreakGrid weeks={s.weeks} />
            <p className="mt-3 text-xs text-muted">
              A week counts when you log at least {s.weeks[0]?.target ?? 3} training day
              {(s.weeks[0]?.target ?? 3) === 1 ? "" : "s"}. The current week can&apos;t break the streak.
            </p>
          </>
        ) : (
          <CardError />
        )}
      </section>

      <section aria-labelledby="records-heading" className={cardClass}>
        <h2 id="records-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          Personal records
        </h2>
        {records ? <RecordsTable records={records} names={names} /> : <CardError />}
      </section>

      <section aria-labelledby="suggestion-heading" className={`${cardClass} lg:col-span-2`}>
        <h2 id="suggestion-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          Progression suggestion
        </h2>
        <p className="mt-2 text-xs text-muted">
          A bounded suggestion computed from your own logged sets — advisory only; nothing changes without your say-so.
        </p>
        {exercises.ok ? <SuggestionCard exercises={ex} /> : <CardError />}
      </section>
    </div>
  );
}

export default function InsightsPage() {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <h1 className="text-2xl font-extrabold sm:text-3xl">
          Insights<span className="text-lime">.</span>
        </h1>
        <p className="mt-1 text-sm text-muted">
          Recovery estimates, readiness, records and overload signals — every number here is computed from what you logged.
        </p>
      </header>

      <Suspense fallback={<LoadingCards count={4} label="Loading insights" />}>
        <InsightsData />
      </Suspense>
    </div>
  );
}
