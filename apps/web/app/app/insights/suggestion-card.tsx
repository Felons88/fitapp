"use client";

import { useState, useTransition } from "react";
import type { ExerciseSummary, ProgressionSuggestion } from "@/lib/api";
import { getSuggestion, type ActionError } from "./actions";

const inputClass =
  "rounded-lg border border-white/15 bg-background px-2.5 py-1.5 text-xs text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime";
const primaryBtn =
  "rounded-lg bg-lime px-3 py-1.5 text-xs font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50";

const ACTION_LABEL: Record<ProgressionSuggestion["action"], string> = {
  increase: "Suggested increase",
  hold: "Hold steady",
  decrease: "Suggested decrease",
  insufficient_data: "Not enough data",
};

const ACTION_CHIP: Record<ProgressionSuggestion["action"], string> = {
  increase: "bg-lime/15 text-lime",
  hold: "bg-white/10 text-muted",
  decrease: "bg-yellow-400/15 text-yellow-300",
  insufficient_data: "bg-white/10 text-muted/70",
};

/**
 * F17 progression suggestion — rendered strictly as advisory. The form asks
 * for the exercise and target rep range; the result is a suggestion with the
 * API's own reason + disclaimer, never an applied change.
 */
export function SuggestionCard({ exercises }: { exercises: ExerciseSummary[] }) {
  const [error, setError] = useState<ActionError | null>(null);
  const [result, setResult] = useState<ProgressionSuggestion | null>(null);
  const [pending, startTransition] = useTransition();

  const submit = (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const fd = new FormData(e.currentTarget);
    setError(null);
    startTransition(async () => {
      const res = await getSuggestion({
        exercise_id: fd.get("exercise_id"),
        rep_min: fd.get("rep_min"),
        rep_max: fd.get("rep_max"),
        pain_reported: fd.get("pain_reported") === "on",
      });
      if (res.ok) setResult(res.value);
      else setError(res.error);
    });
  };

  return (
    <div>
      <form onSubmit={submit} className="mt-3 flex flex-wrap items-end gap-3">
        <div>
          <label htmlFor="sug-exercise" className="block text-xs font-bold text-muted">
            Exercise
          </label>
          <select id="sug-exercise" name="exercise_id" required defaultValue="" className={`${inputClass} mt-1 max-w-56`}>
            <option value="" disabled>
              Choose…
            </option>
            {exercises.map((e) => (
              <option key={e.id} value={e.id}>
                {e.name}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label htmlFor="sug-min" className="block text-xs font-bold text-muted">
            Rep min
          </label>
          <input id="sug-min" name="rep_min" type="number" min={1} max={100} required defaultValue={8} className={`${inputClass} mt-1 w-20`} />
        </div>
        <div>
          <label htmlFor="sug-max" className="block text-xs font-bold text-muted">
            Rep max
          </label>
          <input id="sug-max" name="rep_max" type="number" min={1} max={100} required defaultValue={12} className={`${inputClass} mt-1 w-20`} />
        </div>
        <label htmlFor="sug-pain" className="flex items-center gap-1.5 text-xs font-bold text-muted">
          <input id="sug-pain" name="pain_reported" type="checkbox" className="accent-lime" />
          Pain reported
        </label>
        <button type="submit" disabled={pending} className={primaryBtn}>
          {pending ? "Checking…" : "Suggest"}
        </button>
      </form>
      {result && (
        <div className="mt-3 rounded-xl border border-white/10 bg-background/40 px-4 py-3">
          <div className="flex flex-wrap items-center gap-2">
            <span className={`rounded-full px-2.5 py-0.5 text-xs font-bold ${ACTION_CHIP[result.action]}`}>
              {ACTION_LABEL[result.action]}
            </span>
            {result.weightKg !== null && <span className="text-lg font-extrabold tabular-nums">{result.weightKg} kg</span>}
            <span className="text-xs text-muted">confidence: {result.confidence}</span>
          </div>
          <p className="mt-2 text-xs text-muted">{result.reason}</p>
          <p className="mt-1 text-xs text-muted/70 italic">{result.disclaimer}</p>
        </div>
      )}
      {error && (
        <p role="alert" className="mt-3 rounded-lg border border-red-400/30 bg-red-400/10 px-3 py-1.5 text-xs text-red-200">
          {error.message}
        </p>
      )}
    </div>
  );
}
