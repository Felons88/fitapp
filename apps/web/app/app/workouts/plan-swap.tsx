"use client";

import { useRouter } from "next/navigation";
import { useState, useTransition } from "react";
import type { ExerciseSubstitute } from "@/lib/api";
import { getSubstitutes, swapPlanExercise, type ActionError } from "./plan-actions";

const ghostBtn =
  "rounded-lg border border-white/15 px-2.5 py-1 text-xs font-bold text-muted transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50";
const primaryBtn =
  "rounded-lg bg-lime px-2.5 py-1 text-xs font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50";

type SubState = { status: "loading" } | { status: "error"; message: string } | { status: "ready"; subs: ExerciseSubstitute[] };

/**
 * F16 swap control on one plan exercise row: opens a list of published
 * substitutes, then POSTs the swap with If-Match on the plan version. A 409
 * means the plan changed since the page rendered — we say so and reload the
 * server components rather than retrying silently.
 */
export function PlanSwapControl({
  planId,
  planVersion,
  entryId,
  exerciseId,
  exerciseName,
}: {
  planId: string;
  planVersion: number;
  entryId: string;
  exerciseId: string;
  exerciseName: string;
}) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [state, setState] = useState<SubState | null>(null);
  const [picked, setPicked] = useState<ExerciseSubstitute | null>(null);
  const [error, setError] = useState<ActionError | null>(null);
  const [reloading, setReloading] = useState(false);
  const [conflict, setConflict] = useState(false);
  const [pending, startTransition] = useTransition();

  const load = () => {
    setOpen(true);
    setPicked(null);
    setError(null);
    if (!state || state.status === "error") {
      setState({ status: "loading" });
      void getSubstitutes(exerciseId).then((res) => {
        setState(res.ok ? { status: "ready", subs: res.value } : { status: "error", message: res.error.message });
      });
    }
  };

  const swap = (sub: ExerciseSubstitute) => {
    setError(null);
    setPicked(sub);
    startTransition(async () => {
      const res = await swapPlanExercise({
        planId,
        entryId,
        toExerciseId: sub.exercise_id,
        reasonCode: sub.reason_code,
        version: planVersion,
      });
      if (res.ok) {
        setReloading(true);
        setOpen(false);
        setState(null);
        setPicked(null);
        // The parent keys this control on plan.version — the refetch remounts it fresh.
        router.refresh();
      } else if (res.error.conflict) {
        // Plan changed under us — say so and pull the fresh version rather than retry.
        setConflict(true);
        setReloading(true);
        setOpen(false);
        setState(null);
        setPicked(null);
        setError(null);
        router.refresh();
      } else {
        setPicked(null);
        setError(res.error);
      }
    });
  };

  return (
    <div className="flex flex-col items-start gap-1.5">
      <div className="flex items-center gap-2">
        <button
          type="button"
          onClick={() => (open ? setOpen(false) : load())}
          disabled={pending}
          aria-expanded={open}
          aria-controls={`substitutes-${entryId}`}
          aria-label={`${open ? "Close" : "Show"} substitutes for ${exerciseName}`}
          className={ghostBtn}
        >
          {open ? "Close" : "Swap"}
        </button>
        {reloading && (
          <span role="status" className="text-xs text-muted">
            {conflict ? "Plan changed — reloading…" : "Reloading plan…"}
          </span>
        )}
      </div>
      {open && (
        <div id={`substitutes-${entryId}`} className="block w-full rounded-lg border border-white/10 bg-background/60 p-2.5">
          {!state || state.status === "loading" ? (
            <p role="status" className="text-xs text-muted">
              Loading substitutes…
            </p>
          ) : state.status === "error" ? (
            <p role="alert" className="text-xs text-red-300">
              {state.message}
            </p>
          ) : state.subs.length === 0 ? (
            <p className="text-xs text-muted">No published substitutes for {exerciseName}.</p>
          ) : (
            <ul aria-label={`Published substitutes for ${exerciseName}`} className="flex flex-col gap-1.5">
              {state.subs.map((s) => (
                <li key={s.id} className="flex flex-wrap items-center gap-2">
                  <button
                    type="button"
                    onClick={() => swap(s)}
                    disabled={pending}
                    className={primaryBtn}
                    title={s.note ? `${s.note}${s.provisional ? " (provisional)" : ""}` : s.provisional ? "Provisional substitute" : undefined}
                  >
                    {pending && picked?.id === s.id ? "Swapping…" : `Use ${s.name}`}
                  </button>
                  <span className="rounded-full bg-white/10 px-2 py-0.5 text-[10px] font-bold text-muted">
                    {s.reason_code}
                    {s.provisional ? " · provisional" : ""}
                  </span>
                  {s.note && <span className="text-[11px] text-muted">{s.note}</span>}
                </li>
              ))}
            </ul>
          )}
        </div>
      )}
      {error && (
        <p role="alert" className="rounded-lg border border-red-400/30 bg-red-400/10 px-3 py-1.5 text-xs text-red-200">
          {error.message}
        </p>
      )}
    </div>
  );
}
