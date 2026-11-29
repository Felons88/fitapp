"use client";

import { useState, useTransition } from "react";
import type { CheckinResponse, RecoveryCheckin } from "@/lib/api";
import { submitCheckin, type ActionError } from "./actions";

const inputClass =
  "rounded-lg border border-white/15 bg-background px-2.5 py-1.5 text-xs text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime";
const primaryBtn =
  "rounded-lg bg-lime px-3 py-1.5 text-xs font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50";

const LABEL_CHIP: Record<string, string> = {
  high: "bg-lime/15 text-lime",
  moderate: "bg-yellow-400/15 text-yellow-300",
  low: "bg-red-400/15 text-red-300",
};

function ReadinessResult({ readiness }: { readiness: CheckinResponse["readiness"] }) {
  return (
    <div className="mt-3 rounded-xl border border-white/10 bg-background/40 px-4 py-3">
      <div className="flex flex-wrap items-center gap-2">
        {readiness.status === "scored" ? (
          <>
            <span className="text-2xl font-extrabold tabular-nums">{readiness.score}</span>
            {readiness.label && (
              <span className={`rounded-full px-2.5 py-0.5 text-xs font-bold ${LABEL_CHIP[readiness.label] ?? "bg-white/10 text-muted"}`}>
                {readiness.label} readiness
              </span>
            )}
          </>
        ) : (
          <span className="rounded-full bg-white/10 px-2.5 py-0.5 text-xs font-bold text-muted">readiness unknown</span>
        )}
        {readiness.stop_guidance && (
          <span role="alert" className="rounded-full bg-red-400/15 px-2.5 py-0.5 text-xs font-bold text-red-300">
            pain reported — stop or modify
          </span>
        )}
      </div>
      <p className="mt-2 text-xs text-muted">{readiness.explanation}</p>
      {readiness.missing.length > 0 && (
        <p className="mt-1 text-xs text-muted/70">Missing signals: {readiness.missing.join(", ")} — confidence {readiness.confidence}.</p>
      )}
    </div>
  );
}

/**
 * Today's readiness check-in (F38). Optional signals stay honest — whatever is
 * left blank is reported by the API as "missing" rather than guessed. If a
 * check-in already exists for today the form is prefilled; saving upserts it.
 */
export function CheckinForm({ today, existing }: { today: string; existing: RecoveryCheckin | null }) {
  const [error, setError] = useState<ActionError | null>(null);
  const [result, setResult] = useState<CheckinResponse["readiness"] | null>(null);
  const [saved, setSaved] = useState(false);
  const [pending, startTransition] = useTransition();

  const submit = (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const fd = new FormData(e.currentTarget);
    setError(null);
    setSaved(false);
    startTransition(async () => {
      const res = await submitCheckin({
        local_date: today,
        sleep_hours: fd.get("sleep_hours"),
        energy: fd.get("energy"),
        soreness: fd.get("soreness"),
        pain_reported: fd.get("pain_reported") === "on",
      });
      if (res.ok) {
        setResult(res.value.readiness);
        setSaved(true);
      } else {
        setError(res.error);
      }
    });
  };

  const num = (v: number | null) => (v === null ? "" : String(v));

  return (
    <div>
      {existing && !result && (
        <p className="mt-2 text-xs text-muted">
          Already checked in today
          {existing.sleep_hours !== null ? ` · slept ${existing.sleep_hours}h` : ""}
          {existing.energy !== null ? ` · energy ${existing.energy}/5` : ""}
          {existing.soreness !== null ? ` · soreness ${existing.soreness}/5` : ""}
          {existing.pain_reported ? " · pain reported" : ""}
          . Saving again updates it.
        </p>
      )}
      <form onSubmit={submit} className="mt-3 flex flex-wrap items-end gap-3">
        <div>
          <label htmlFor="ci-sleep" className="block text-xs font-bold text-muted">
            Sleep (h)
          </label>
          <input
            id="ci-sleep"
            name="sleep_hours"
            type="number"
            min={0}
            max={24}
            step={0.5}
            defaultValue={num(existing?.sleep_hours ?? null)}
            className={`${inputClass} mt-1 w-20`}
            placeholder="—"
          />
        </div>
        <div>
          <label htmlFor="ci-energy" className="block text-xs font-bold text-muted">
            Energy
          </label>
          <select id="ci-energy" name="energy" defaultValue={num(existing?.energy ?? null)} className={`${inputClass} mt-1`}>
            <option value="">—</option>
            {[1, 2, 3, 4, 5].map((n) => (
              <option key={n} value={n}>
                {n}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label htmlFor="ci-soreness" className="block text-xs font-bold text-muted">
            Soreness
          </label>
          <select id="ci-soreness" name="soreness" defaultValue={num(existing?.soreness ?? null)} className={`${inputClass} mt-1`}>
            <option value="">—</option>
            {[1, 2, 3, 4, 5].map((n) => (
              <option key={n} value={n}>
                {n}
              </option>
            ))}
          </select>
        </div>
        <label htmlFor="ci-pain" className="flex items-center gap-1.5 text-xs font-bold text-muted">
          <input id="ci-pain" name="pain_reported" type="checkbox" defaultChecked={existing?.pain_reported ?? false} className="accent-lime" />
          Pain today
        </label>
        <button type="submit" disabled={pending} className={primaryBtn}>
          {pending ? "Saving…" : existing ? "Update check-in" : "Check in"}
        </button>
      </form>
      <p className="mt-2 text-xs text-muted/70">
        Optional signals stay optional — a simple heuristic scores what you share and says what&apos;s missing. Not medical advice.
      </p>
      {result && <ReadinessResult readiness={result} />}
      {saved && (
        <p aria-live="polite" className="mt-2 text-xs text-lime">
          Check-in saved for {today}.
        </p>
      )}
      {error && (
        <p role="alert" className="mt-3 rounded-lg border border-red-400/30 bg-red-400/10 px-3 py-1.5 text-xs text-red-200">
          {error.message}
        </p>
      )}
    </div>
  );
}
