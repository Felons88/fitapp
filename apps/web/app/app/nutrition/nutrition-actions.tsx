"use client";

import { useRef, useState, useTransition } from "react";
import { addFood, addWater } from "./actions";

const inputClass =
  "w-full rounded-lg border border-white/15 bg-background px-3 py-2 text-sm text-foreground placeholder:text-muted/50 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime";

/**
 * Quick-add controls for today's log: a one-tap 250 ml water entry and a
 * manual food form. Both go through server actions that re-read the session
 * cookie; errors come back as serializable ActionResults.
 */
export function NutritionActions() {
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();
  const formRef = useRef<HTMLFormElement>(null);

  const runWater = () => {
    setError(null);
    setNotice(null);
    startTransition(async () => {
      const res = await addWater();
      if (res.ok) setNotice("Added 250 ml of water.");
      else setError(res.error.message);
    });
  };

  const submitFood = (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const fd = new FormData(e.currentTarget);
    setError(null);
    setNotice(null);
    startTransition(async () => {
      const res = await addFood({
        description: fd.get("description"),
        kcal: fd.get("kcal"),
        proteinG: fd.get("protein_g"),
      });
      if (res.ok) {
        setNotice(`Logged “${res.value.description}”.`);
        formRef.current?.reset();
      } else {
        setError(res.error.message);
      }
    });
  };

  return (
    <section aria-labelledby="log-heading" className="rounded-2xl border border-white/10 bg-surface/70 p-5">
      <h2 id="log-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
        Log for today
      </h2>

      <div className="mt-4 flex flex-col gap-4 sm:flex-row sm:items-start">
        <button
          type="button"
          onClick={runWater}
          disabled={pending}
          className="shrink-0 rounded-xl bg-lime px-4 py-2.5 text-sm font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50"
        >
          {pending ? "Logging…" : "+ Add water (250 ml)"}
        </button>

        <form ref={formRef} onSubmit={submitFood} className="grid min-w-0 flex-1 grid-cols-1 gap-2 sm:grid-cols-[1fr_90px_90px_auto]">
          <label className="sr-only" htmlFor="food-desc">Food description</label>
          <input id="food-desc" name="description" type="text" required maxLength={160} placeholder="e.g. Chicken bowl" className={inputClass} />
          <label className="sr-only" htmlFor="food-kcal">Calories (optional)</label>
          <input id="food-kcal" name="kcal" type="number" min={0} max={5000} step={1} inputMode="numeric" placeholder="kcal" className={inputClass} />
          <label className="sr-only" htmlFor="food-protein">Protein in grams (optional)</label>
          <input id="food-protein" name="protein_g" type="number" min={0} max={500} step="0.1" inputMode="decimal" placeholder="protein g" className={inputClass} />
          <button
            type="submit"
            disabled={pending}
            className="rounded-xl border border-lime/50 px-4 py-2.5 text-sm font-bold text-lime transition-colors hover:bg-lime/10 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50"
          >
            Add food
          </button>
        </form>
      </div>

      {notice && (
        <p className="mt-3 rounded-xl border border-lime/30 bg-lime/10 px-4 py-2 text-sm text-lime" aria-live="polite">
          {notice}
        </p>
      )}
      {error && (
        <p role="alert" className="mt-3 rounded-xl border border-red-400/30 bg-red-400/10 px-4 py-2 text-sm text-red-200">
          {error}
        </p>
      )}
    </section>
  );
}
