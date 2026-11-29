import { Suspense } from "react";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import {
  ApiError,
  getProgression,
  getVolumeAnalytics,
  isUuid,
  listExercises,
  type ExerciseSummary,
  type ProgressionResult,
  type VolumeResult,
} from "@/lib/api";
import {
  getProgress,
  getStreak,
  listAchievements,
  type Achievements,
  type Progress,
  type Streak,
  type StreakWeek,
} from "@/lib/data";
import { ApiDown, CardError, LoadingCards, SignInRequired } from "../_components/data-states";

export const metadata: Metadata = {
  title: "Progress",
  description: "Streaks, records and weekly training volume.",
};

const SESSION_COOKIE = "session";

const settled = <T,>(p: Promise<T>) => p.then((v) => ({ ok: true as const, v })).catch((e: unknown) => ({ ok: false as const, e }));

const cardClass = "rounded-2xl border border-white/10 bg-surface/70 p-5";

/** One cell per week, oldest → newest. Current week gets a dashed lime outline. */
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

/** Hand-rolled accessible SVG bar chart of weekly volume (kg). */
function VolumeBars({ weekly }: { weekly: Progress["weekly_volume"] }) {
  const W = 480;
  const H = 140;
  const PAD = 8;
  const max = Math.max(...weekly.map((w) => w.volume_kg), 1);
  const barW = (W - PAD * 2) / weekly.length;

  return (
    <figure className="mt-4">
      <svg
        viewBox={`0 0 ${W} ${H}`}
        role="img"
        aria-label={`Weekly volume for the last ${weekly.length} weeks, peaking at ${Math.round(max)} kg`}
        className="h-auto w-full"
      >
        {weekly.map((w, i) => {
          const h = Math.max(2, (w.volume_kg / max) * (H - PAD * 2 - 14));
          const x = PAD + i * barW;
          const y = H - PAD - h;
          return (
            <g key={w.week_start}>
              <rect x={x + 1.5} y={y} width={Math.max(1, barW - 3)} height={h} rx={2} className="fill-lime/80">
                <title>{`Week of ${w.week_start}: ${Math.round(w.volume_kg)} kg across ${w.sets} sets`}</title>
              </rect>
            </g>
          );
        })}
      </svg>
      <figcaption className="mt-2 flex justify-between text-xs text-muted">
        <span>{weekly[0]?.week_start}</span>
        <span>Volume (kg) per week</span>
        <span>{weekly[weekly.length - 1]?.week_start}</span>
      </figcaption>
      {/* Same data in text form for screen readers */}
      <ul className="sr-only">
        {weekly.map((w) => (
          <li key={w.week_start}>{`Week of ${w.week_start}: ${Math.round(w.volume_kg)} kg, ${w.sets} sets`}</li>
        ))}
      </ul>
    </figure>
  );
}

function RecordsTable({ records }: { records: Progress["records"] }) {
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
            <td className="py-2 pr-4 font-mono text-xs">{r.exercise_id.slice(0, 8)}</td>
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

function AchievementList({ achievements }: { achievements: Achievements }) {
  const earned = new Map(achievements.earned.map((a) => [a.code, a.earned_at]));
  if (achievements.available.length === 0) {
    return <p className="mt-3 text-sm text-muted">No achievements published yet.</p>;
  }
  return (
    <ul className="mt-3 flex flex-col gap-2">
      {achievements.available.map((a) => {
        const at = earned.get(a.code);
        return (
          <li key={a.code} className="flex items-start justify-between gap-4 rounded-xl border border-white/10 bg-background/40 px-4 py-3">
            <div className="min-w-0">
              <p className={`text-sm font-bold ${at ? "text-foreground" : "text-muted"}`}>{a.name}</p>
              <p className="text-xs text-muted">{a.description}</p>
            </div>
            <span
              className={`shrink-0 rounded-full px-2.5 py-0.5 text-xs font-bold ${
                at ? "bg-lime/15 text-lime" : "bg-white/10 text-muted/70"
              }`}
            >
              {at ? `Earned ${new Date(at).toLocaleDateString()}` : "Locked"}
            </span>
          </li>
        );
      })}
    </ul>
  );
}

/** Rows of the volume table shown at once — newest weeks last, capped for readability. */
const VOLUME_ROWS_SHOWN = 30;

type SearchParams = Promise<Record<string, string | string[] | undefined>>;

function firstParam(v: string | string[] | undefined): string | undefined {
  return Array.isArray(v) ? v[0] : v;
}

function exerciseLabel(id: string, names: Map<string, string>): string {
  return names.get(id) ?? id.slice(0, 8);
}

/** No-JS-friendly GET form: choosing an exercise reloads the page with ?exercise_id=. */
function ExerciseSelector({
  exercises,
  selected,
}: {
  exercises: ExerciseSummary[];
  selected: string | undefined;
}) {
  return (
    <form method="get" action="/app/progress" className="mt-3 flex flex-wrap items-center gap-2">
      <label htmlFor="exercise-select" className="text-xs font-bold text-muted">
        Exercise
      </label>
      <select
        id="exercise-select"
        name="exercise_id"
        defaultValue={selected ?? ""}
        className="rounded-lg border border-white/15 bg-background px-3 py-2 text-sm text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
      >
        <option value="">Choose an exercise…</option>
        {exercises.map((e) => (
          <option key={e.id} value={e.id}>
            {e.name}
          </option>
        ))}
      </select>
      <button
        type="submit"
        className="rounded-lg border border-lime/50 px-3 py-2 text-xs font-bold text-lime transition-colors hover:bg-lime/10 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
      >
        View
      </button>
    </form>
  );
}

function E1rmTable({ result, name }: { result: ProgressionResult; name: string }) {
  if (result.points.length === 0) {
    return <p className="mt-3 text-sm text-muted">No weighted sets logged for {name} yet — the estimate appears once you log sets.</p>;
  }
  return (
    <>
      <table className="mt-3 w-full text-sm">
        <thead>
          <tr className="border-b border-white/10 text-left text-xs uppercase tracking-widest text-muted">
            <th scope="col" className="py-2 pr-4 font-medium">Date</th>
            <th scope="col" className="py-2 pr-4 font-medium">est. 1RM</th>
            <th scope="col" className="py-2 pr-4 font-medium">Best weight</th>
            <th scope="col" className="py-2 font-medium">Reps</th>
          </tr>
        </thead>
        <tbody>
          {result.points.map((p) => (
            <tr key={p.date} className="border-b border-white/5">
              <td className="py-2 pr-4 text-muted">{p.date}</td>
              <td className="py-2 pr-4 font-bold tabular-nums">{p.e1rm.toFixed(1)} kg est.</td>
              <td className="py-2 pr-4 tabular-nums">{p.bestWeightKg.toFixed(1)} kg</td>
              <td className="py-2 tabular-nums">{p.reps}</td>
            </tr>
          ))}
        </tbody>
      </table>
      <p className="mt-2 text-xs text-muted">
        est. 1RM — an Epley estimate from your best logged set each day, not a measured max.
      </p>
    </>
  );
}

function VolumeTable({ result, names }: { result: VolumeResult; names: Map<string, string> }) {
  if (result.weeks.length === 0) {
    return <p className="mt-3 text-sm text-muted">No volume logged yet — weighted sets will build this table.</p>;
  }
  const rows = result.weeks.slice(-VOLUME_ROWS_SHOWN);
  return (
    <>
      {result.weeks.length > VOLUME_ROWS_SHOWN && (
        <p className="mt-2 text-xs text-muted">Showing the latest {VOLUME_ROWS_SHOWN} weekly buckets.</p>
      )}
      <table className="mt-3 w-full text-sm">
        <thead>
          <tr className="border-b border-white/10 text-left text-xs uppercase tracking-widest text-muted">
            <th scope="col" className="py-2 pr-4 font-medium">Week of</th>
            <th scope="col" className="py-2 pr-4 font-medium">Exercise</th>
            <th scope="col" className="py-2 pr-4 font-medium">Sets</th>
            <th scope="col" className="py-2 pr-4 font-medium">Reps</th>
            <th scope="col" className="py-2 font-medium">Volume</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((w) => (
            <tr key={`${w.weekStart}-${w.exerciseId}`} className="border-b border-white/5">
              <td className="py-2 pr-4 text-muted">{w.weekStart}</td>
              <td className="max-w-40 truncate py-2 pr-4 font-bold" title={exerciseLabel(w.exerciseId, names)}>
                {exerciseLabel(w.exerciseId, names)}
              </td>
              <td className="py-2 pr-4 tabular-nums">{w.sets}</td>
              <td className="py-2 pr-4 tabular-nums">{w.totalReps}</td>
              <td className="py-2 tabular-nums">{w.volumeKg.toLocaleString()} {result.unit}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </>
  );
}

async function ProgressData({ searchParams }: { searchParams: SearchParams }) {
  const sp = await searchParams;
  const rawExercise = firstParam(sp.exercise_id);
  const exerciseId = isUuid(rawExercise) ? rawExercise : undefined;

  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <SignInRequired />;

  const [streak, progress, achievements, exercises, progression, volume] = await Promise.all([
    settled(getStreak(token).then((r) => r.data)),
    settled(getProgress(token, 12).then((r) => r.data)),
    settled(listAchievements(token).then((r) => r.data)),
    settled(listExercises(token).then((r) => r.data)),
    exerciseId ? settled(getProgression(token, exerciseId).then((r) => r.data)) : Promise.resolve(null),
    settled(getVolumeAnalytics(token, exerciseId).then((r) => r.data)),
  ]);

  if (!streak.ok && !progress.ok && !achievements.ok && !volume.ok) {
    const firstErr = ([streak, progress, achievements, volume].find((r) => !r.ok) as { e: unknown } | undefined)?.e;
    if (firstErr instanceof ApiError && firstErr.status === 401) return <SignInRequired />;
    return <ApiDown message={firstErr instanceof ApiError ? firstErr.message : "The RepSense service could not be reached."} />;
  }

  const s: Streak | null = streak.ok ? streak.v : null;
  const p: Progress | null = progress.ok ? progress.v : null;
  const a: Achievements | null = achievements.ok ? achievements.v : null;
  const ex: ExerciseSummary[] | null = exercises.ok ? exercises.v : null;
  const prog: ProgressionResult | null = progression && progression.ok ? progression.v : null;
  const progFailed = progression !== null && !progression.ok;
  const vol: VolumeResult | null = volume.ok ? volume.v : null;

  const names = new Map<string, string>((ex ?? []).map((e) => [e.id, e.name]));
  const selectedName = exerciseId ? exerciseLabel(exerciseId, names) : null;

  return (
    <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
      <section aria-labelledby="streak-heading" className={cardClass}>
        <div className="flex items-baseline justify-between gap-4">
          <h2 id="streak-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
            Consistency — last 12 weeks
          </h2>
          {s && (
            <p className="text-sm font-extrabold text-lime">
              {s.streakWeeks} wk streak
            </p>
          )}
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

      <section aria-labelledby="volume-heading" className={cardClass}>
        <h2 id="volume-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          Weekly volume
        </h2>
        {p ? (
          p.weekly_volume.length === 0 || p.weekly_volume.every((w) => w.volume_kg === 0) ? (
            <p className="mt-3 text-sm text-muted">No volume logged yet — weighted sets will build this chart.</p>
          ) : (
            <VolumeBars weekly={p.weekly_volume} />
          )
        ) : (
          <CardError />
        )}
      </section>

      <section aria-labelledby="records-heading" className={cardClass}>
        <h2 id="records-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          Personal records
        </h2>
        {p ? <RecordsTable records={p.records} /> : <CardError />}
      </section>

      <section aria-labelledby="achievements-heading" className={cardClass}>
        <h2 id="achievements-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          Achievements
        </h2>
        {a ? <AchievementList achievements={a} /> : <CardError />}
      </section>

      <section aria-labelledby="e1rm-heading" className={cardClass}>
        <h2 id="e1rm-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          Estimated 1RM progression
        </h2>
        {ex === null ? <CardError /> : <ExerciseSelector exercises={ex} selected={exerciseId} />}
        {selectedName === null ? (
          <p className="mt-3 text-sm text-muted">Pick an exercise to see its estimated 1RM curve.</p>
        ) : progFailed ? (
          <CardError />
        ) : prog ? (
          <div className="mt-1">
            <p className="mt-3 text-sm font-bold">{selectedName}</p>
            <E1rmTable result={prog} name={selectedName} />
          </div>
        ) : null}
      </section>

      <section aria-labelledby="vol-analytics-heading" className={cardClass}>
        <h2 id="vol-analytics-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          Weekly volume{selectedName ? ` — ${selectedName}` : " — all exercises"}
        </h2>
        {vol ? <VolumeTable result={vol} names={names} /> : <CardError />}
      </section>
    </div>
  );
}

export default function ProgressPage({ searchParams }: PageProps<"/app/progress">) {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <h1 className="text-2xl font-extrabold sm:text-3xl">
          Progress<span className="text-lime">.</span>
        </h1>
        <p className="mt-1 text-sm text-muted">Consistency, volume and records — all computed from your logged sessions.</p>
      </header>

      <Suspense fallback={<LoadingCards label="Loading progress" />}>
        <ProgressData searchParams={searchParams} />
      </Suspense>
    </div>
  );
}
