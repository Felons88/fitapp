"use client";

import { Fragment, useState } from "react";
import type { WorkoutSet, WorkoutSummary } from "@/lib/data";
import { estimateE1rm } from "@/lib/data";
import { getWorkoutSets } from "./actions";

type SetsState = { status: "loading" } | { status: "error"; message: string } | { status: "ready"; sets: WorkoutSet[] };

function SetsDetail({ state }: { state: SetsState }) {
  if (state.status === "loading") return <p className="text-sm text-muted">Loading sets…</p>;
  if (state.status === "error") {
    return (
      <p role="alert" className="text-sm text-red-300">
        {state.message}
      </p>
    );
  }
  if (state.sets.length === 0) return <p className="text-sm text-muted">No sets confirmed for this session yet.</p>;

  const byExercise = new Map<string, WorkoutSet[]>();
  for (const s of state.sets) {
    const list = byExercise.get(s.exercise_id) ?? [];
    list.push(s);
    byExercise.set(s.exercise_id, list);
  }

  return (
    <div className="flex flex-col gap-3">
      {[...byExercise.entries()].map(([exerciseId, sets]) => (
        <div key={exerciseId}>
          <p className="text-xs font-bold uppercase tracking-widest text-muted">
            Exercise <span className="font-mono normal-case">{exerciseId.slice(0, 8)}</span>
          </p>
          <table className="mt-1 w-full text-sm">
            <thead>
              <tr className="text-left text-xs text-muted">
                <th scope="col" className="py-1 pr-4 font-medium">Set</th>
                <th scope="col" className="py-1 pr-4 font-medium">Reps</th>
                <th scope="col" className="py-1 pr-4 font-medium">Weight</th>
                <th scope="col" className="py-1 pr-4 font-medium">e1RM</th>
                <th scope="col" className="py-1 font-medium">Source</th>
              </tr>
            </thead>
            <tbody>
              {sets
                .slice()
                .sort((a, b) => a.set_index - b.set_index)
                .map((s) => (
                  <tr key={s.id} className="border-t border-white/5">
                    <td className="py-1.5 pr-4 tabular-nums">{s.set_index + 1}</td>
                    <td className="py-1.5 pr-4 tabular-nums">{s.reps}</td>
                    <td className="py-1.5 pr-4 tabular-nums">{s.weight === null ? "—" : `${s.weight} ${s.unit}`}</td>
                    <td className="py-1.5 pr-4 tabular-nums">
                      {s.weight === null ? "—" : `${estimateE1rm(s.weight, s.reps).toFixed(1)} ${s.unit} est.`}
                    </td>
                    <td className="py-1.5 text-muted">{s.source}</td>
                  </tr>
                ))}
            </tbody>
          </table>
        </div>
      ))}
    </div>
  );
}

/**
 * Workout rows with expandable set detail. Sets are fetched once per workout
 * via the getWorkoutSets server action the first time a row is opened.
 */
export function WorkoutTable({ workouts }: { workouts: WorkoutSummary[] }) {
  const [open, setOpen] = useState<Set<string>>(new Set());
  const [sets, setSets] = useState<Record<string, SetsState>>({});

  const toggle = (id: string) => {
    setOpen((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
    if (!sets[id]) {
      setSets((prev) => ({ ...prev, [id]: { status: "loading" } }));
      void getWorkoutSets(id).then((res) => {
        setSets((prev) => ({
          ...prev,
          [id]: res.ok ? { status: "ready", sets: res.value } : { status: "error", message: res.error.message },
        }));
      });
    }
  };

  return (
    <table className="w-full text-sm">
      <thead>
        <tr className="border-b border-white/10 text-left text-xs uppercase tracking-widest text-muted">
          <th scope="col" className="py-2 pr-4 font-medium"><span className="sr-only">Expand</span></th>
          <th scope="col" className="py-2 pr-4 font-medium">Workout</th>
          <th scope="col" className="py-2 pr-4 font-medium">Started</th>
          <th scope="col" className="py-2 font-medium">Status</th>
        </tr>
      </thead>
      <tbody>
        {workouts.map((workout) => {
          const expanded = open.has(workout.id);
          return (
            <Fragment key={workout.id}>
              <tr className="border-b border-white/5">
                <td className="py-2.5 pr-2">
                  <button
                    type="button"
                    aria-expanded={expanded}
                    aria-controls={`sets-${workout.id}`}
                    aria-label={`${expanded ? "Collapse" : "Expand"} sets for ${workout.title}`}
                    onClick={() => toggle(workout.id)}
                    className="grid h-7 w-7 place-items-center rounded-lg border border-white/15 text-muted transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
                  >
                    <svg aria-hidden viewBox="0 0 24 24" className={`h-3 w-3 transition-transform ${expanded ? "rotate-90" : ""}`} fill="none" stroke="currentColor" strokeWidth="3" strokeLinecap="round">
                      <path d="M9 6l6 6-6 6" />
                    </svg>
                  </button>
                </td>
                <td className="py-2.5 pr-4 font-bold">{workout.title}</td>
                <td className="py-2.5 pr-4 text-muted">{new Date(workout.started_at).toLocaleString()}</td>
                <td className="py-2.5">
                  <span
                    className={`rounded-full px-2.5 py-0.5 text-xs font-bold ${
                      workout.status === "completed" ? "bg-lime/15 text-lime" : "bg-white/10 text-muted"
                    }`}
                  >
                    {workout.status}
                  </span>
                </td>
              </tr>
              {expanded && (
                <tr id={`sets-${workout.id}`} className="border-b border-white/5">
                  <td />
                  <td colSpan={3} className="py-3 pr-4">
                    <SetsDetail state={sets[workout.id] ?? { status: "loading" }} />
                  </td>
                </tr>
              )}
            </Fragment>
          );
        })}
      </tbody>
    </table>
  );
}
