"use client";

import { useState, useTransition } from "react";
import type { ExerciseSummary, Routine } from "@/lib/api";
import { copyRoutine, deleteRoutine, updateRoutine, type ActionError } from "./actions";
import { ErrorNote, RoutineBuilderForm } from "./routine-builder";

const ghostBtn =
  "rounded-xl border border-white/15 px-4 py-2 text-sm font-bold text-muted transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50";
const dangerBtn =
  "rounded-xl border border-red-400/40 px-4 py-2 text-sm font-bold text-red-300 transition-colors hover:bg-red-400/10 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-red-300 disabled:cursor-not-allowed disabled:opacity-50";

type Confirm = "archive" | "delete" | null;

/**
 * One routine card: the ordered exercise list plus Edit / Copy / Archive /
 * Delete controls. Mutations send the rendered `version` as If-Match — a 409
 * means the routine changed since the page loaded; the action refreshes the
 * list and we show the conflict verbatim rather than retrying blindly.
 * Archive and delete are two-step explicit confirmations.
 */
export function RoutineCard({ routine, exercises }: { routine: Routine; exercises: ExerciseSummary[] }) {
  const [editing, setEditing] = useState(false);
  const [confirming, setConfirming] = useState<Confirm>(null);
  const [error, setError] = useState<ActionError | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();

  const names = new Map(exercises.map((e) => [e.id, e.name]));
  const exerciseName = (id: string) => names.get(id) ?? id.slice(0, 8);
  const ordered = [...routine.exercises].sort((a, b) => a.position - b.position);

  const runCopy = () => {
    setError(null);
    setNotice(null);
    startTransition(async () => {
      const res = await copyRoutine({ id: routine.id });
      if (res.ok) setNotice(`Copied as “${res.value.name}” — it now appears in your routines list.`);
      else setError(res.error);
    });
  };

  const runArchive = () => {
    setError(null);
    startTransition(async () => {
      const res = await updateRoutine({ id: routine.id, version: routine.version, archived: true });
      // The list endpoint hides archived routines, so a successful archive makes
      // this card disappear after the action's refresh().
      if (!res.ok) {
        setError(res.error);
        setConfirming(null);
      }
    });
  };

  const runDelete = () => {
    setError(null);
    startTransition(async () => {
      const res = await deleteRoutine({ id: routine.id, version: routine.version });
      if (!res.ok) {
        setError(res.error);
        setConfirming(null);
      }
    });
  };

  return (
    <article className="rounded-2xl border border-white/10 bg-surface/70 p-5">
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <div className="flex flex-wrap items-baseline gap-2">
          <h3 className="text-base font-extrabold">{routine.name}</h3>
          {routine.archived && (
            <span className="rounded-full bg-white/10 px-2.5 py-0.5 text-xs font-bold text-muted">archived</span>
          )}
        </div>
        <span className="text-xs text-muted">v{routine.version}</span>
      </div>

      {editing ? (
        <div className="mt-4">
          <RoutineBuilderForm mode="edit" routine={routine} exercises={exercises} onClose={() => setEditing(false)} />
        </div>
      ) : (
        <>
          {ordered.length === 0 ? (
            <p className="mt-3 text-sm text-muted">No exercises in this routine yet — edit it to add some.</p>
          ) : (
            <table aria-label={`Exercises in ${routine.name}`} className="mt-3 w-full text-sm">
              <thead>
                <tr className="text-left text-xs uppercase tracking-widest text-muted">
                  <th scope="col" className="py-1 pr-4 font-medium">
                    #
                  </th>
                  <th scope="col" className="py-1 pr-4 font-medium">
                    Exercise
                  </th>
                  <th scope="col" className="py-1 pr-4 font-medium">
                    Sets × reps
                  </th>
                  <th scope="col" className="py-1 font-medium">
                    Rest
                  </th>
                </tr>
              </thead>
              <tbody>
                {ordered.map((e, i) => (
                  <tr key={e.id} className="border-t border-white/5">
                    <td className="py-2 pr-4 text-xs text-muted">{i + 1}</td>
                    <th scope="row" className="py-2 pr-4 text-left font-bold">
                      {exerciseName(e.exercise_id)}
                    </th>
                    <td className="py-2 pr-4 tabular-nums">
                      {e.target_sets} × {e.rep_min}–{e.rep_max}
                    </td>
                    <td className="py-2 tabular-nums text-muted">{e.rest_seconds}s</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </>
      )}

      {notice && (
        <p aria-live="polite" className="mt-3 rounded-xl border border-lime/30 bg-lime/10 px-4 py-2 text-sm text-lime">
          {notice}
        </p>
      )}
      {error && <ErrorNote error={error} />}

      {!editing && (
        <div className="mt-4 flex flex-wrap items-center gap-2">
          <button
            type="button"
            onClick={() => {
              setEditing(true);
              setConfirming(null);
              setError(null);
              setNotice(null);
            }}
            disabled={pending}
            className={ghostBtn}
          >
            Edit
          </button>
          <button type="button" onClick={runCopy} disabled={pending} className={ghostBtn}>
            {pending ? "Working…" : "Copy"}
          </button>
          {confirming === "archive" ? (
            <>
              <span className="text-xs text-muted">Archive this routine? It&apos;ll disappear from this list.</span>
              <button type="button" onClick={runArchive} disabled={pending} className={dangerBtn}>
                {pending ? "Archiving…" : "Confirm archive"}
              </button>
              <button type="button" onClick={() => setConfirming(null)} disabled={pending} className={ghostBtn}>
                Keep
              </button>
            </>
          ) : confirming === "delete" ? (
            <>
              <span className="text-xs text-red-300">Delete this routine? This can&apos;t be undone.</span>
              <button type="button" onClick={runDelete} disabled={pending} className={dangerBtn}>
                {pending ? "Deleting…" : "Confirm delete"}
              </button>
              <button type="button" onClick={() => setConfirming(null)} disabled={pending} className={ghostBtn}>
                Keep
              </button>
            </>
          ) : (
            <>
              <button type="button" onClick={() => setConfirming("archive")} disabled={pending} className={ghostBtn}>
                Archive
              </button>
              <button type="button" onClick={() => setConfirming("delete")} disabled={pending} className={dangerBtn}>
                Delete
              </button>
            </>
          )}
        </div>
      )}
    </article>
  );
}
