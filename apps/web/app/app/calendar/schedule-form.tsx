"use client";

import { useRef, useState, useTransition } from "react";
import { scheduleSession, type ActionError } from "./actions";

const inputClass =
  "w-full rounded-lg border border-white/15 bg-background px-3 py-2 text-sm text-foreground placeholder:text-muted/50 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime";

/**
 * Schedule form: title + local date. `defaultDate` comes from the server (the
 * displayed month, or today when the month is current) so SSR and hydration agree.
 */
export function ScheduleForm({ defaultDate }: { defaultDate: string }) {
  const [error, setError] = useState<ActionError | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();
  const formRef = useRef<HTMLFormElement>(null);

  const submit = (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const fd = new FormData(e.currentTarget);
    setError(null);
    setNotice(null);
    startTransition(async () => {
      const res = await scheduleSession({ title: fd.get("title"), local_date: fd.get("local_date") });
      if (res.ok) {
        setNotice(`Scheduled “${res.value.title}” for ${res.value.local_date}.`);
        formRef.current?.reset();
      } else {
        setError(res.error);
      }
    });
  };

  return (
    <section aria-labelledby="schedule-heading" className="rounded-2xl border border-white/10 bg-surface/70 p-5">
      <h2 id="schedule-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
        Schedule a session
      </h2>
      <form ref={formRef} onSubmit={submit} className="mt-4 grid grid-cols-1 gap-2 sm:grid-cols-[1fr_170px_auto]">
        <div>
          <label htmlFor="schedule-title" className="sr-only">
            Session title
          </label>
          <input
            id="schedule-title"
            name="title"
            type="text"
            required
            maxLength={120}
            placeholder="e.g. Upper body, Rest day"
            className={inputClass}
          />
        </div>
        <div>
          <label htmlFor="schedule-date" className="sr-only">
            Date
          </label>
          <input id="schedule-date" name="local_date" type="date" required defaultValue={defaultDate} className={inputClass} />
        </div>
        <button
          type="submit"
          disabled={pending}
          className="rounded-xl bg-lime px-4 py-2 text-sm font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50"
        >
          {pending ? "Scheduling…" : "Schedule"}
        </button>
      </form>
      <p className="mt-2 text-xs text-muted">
        Planned entries are intent only — streaks and reports count real logged workouts, not scheduled ones.
      </p>
      {notice && (
        <p aria-live="polite" className="mt-3 rounded-xl border border-lime/30 bg-lime/10 px-4 py-2 text-sm text-lime">
          {notice}
        </p>
      )}
      {error && (
        <p role="alert" className="mt-3 rounded-xl border border-red-400/30 bg-red-400/10 px-4 py-2 text-sm text-red-200">
          {error.message}
        </p>
      )}
    </section>
  );
}
