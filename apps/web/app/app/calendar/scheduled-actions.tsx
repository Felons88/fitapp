"use client";

import { useState, useTransition } from "react";
import type { ScheduledSession } from "@/lib/api";
import { deleteScheduled, rescheduleSession, skipSession, type ActionError } from "./actions";

const ghostBtn =
  "rounded-lg border border-white/15 px-3 py-1.5 text-xs font-bold text-muted transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50";
const dangerBtn =
  "rounded-lg border border-red-400/40 px-3 py-1.5 text-xs font-bold text-red-300 transition-colors hover:bg-red-400/10 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-red-300 disabled:cursor-not-allowed disabled:opacity-50";
const primaryBtn =
  "rounded-lg bg-lime px-3 py-1.5 text-xs font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50";
const inputClass =
  "rounded-lg border border-white/15 bg-background px-2.5 py-1.5 text-xs text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime";

/**
 * Actions on one 'planned' scheduled entry: skip, reschedule and delete — each
 * sends the rendered `version` as If-Match, so a 409 conflict is surfaced
 * honestly instead of overwriting a change made elsewhere. Delete is a
 * two-step explicit confirmation; skip is final per the API.
 */
export function ScheduledEntryActions({ entry }: { entry: ScheduledSession }) {
  const [rescheduling, setRescheduling] = useState(false);
  const [newDate, setNewDate] = useState(entry.local_date);
  const [confirming, setConfirming] = useState(false);
  const [error, setError] = useState<ActionError | null>(null);
  const [pending, startTransition] = useTransition();

  const run = (action: () => Promise<{ ok: true; value: unknown } | { ok: false; error: ActionError }>, done?: () => void) => {
    setError(null);
    startTransition(async () => {
      const res = await action();
      if (res.ok) done?.();
      else setError(res.error);
    });
  };

  return (
    <div className="mt-2 flex flex-col gap-2">
      <div className="flex flex-wrap items-center gap-2">
        <button
          type="button"
          onClick={() => run(() => skipSession({ id: entry.id, version: entry.version }))}
          disabled={pending}
          title="Mark skipped — this is final"
          className={ghostBtn}
        >
          Skip
        </button>
        {rescheduling ? (
          <>
            <label htmlFor={`resched-${entry.id}`} className="sr-only">
              New date for {entry.title}
            </label>
            <input
              id={`resched-${entry.id}`}
              type="date"
              value={newDate}
              onChange={(e) => setNewDate(e.target.value)}
              className={inputClass}
            />
            <button
              type="button"
              onClick={() =>
                run(
                  () => rescheduleSession({ id: entry.id, version: entry.version, local_date: newDate }),
                  () => setRescheduling(false),
                )
              }
              disabled={pending || !newDate}
              className={primaryBtn}
            >
              {pending ? "Moving…" : "Move"}
            </button>
            <button type="button" onClick={() => setRescheduling(false)} disabled={pending} className={ghostBtn}>
              Cancel
            </button>
          </>
        ) : (
          <button
            type="button"
            onClick={() => {
              setRescheduling(true);
              setConfirming(false);
              setError(null);
            }}
            disabled={pending}
            className={ghostBtn}
          >
            Reschedule
          </button>
        )}
        {confirming ? (
          <>
            <span className="text-xs text-red-300">Remove this planned session?</span>
            <button type="button" onClick={() => run(() => deleteScheduled({ id: entry.id, version: entry.version }))} disabled={pending} className={dangerBtn}>
              {pending ? "Removing…" : "Confirm"}
            </button>
            <button type="button" onClick={() => setConfirming(false)} disabled={pending} className={ghostBtn}>
              Keep
            </button>
          </>
        ) : (
          <button
            type="button"
            onClick={() => {
              setConfirming(true);
              setRescheduling(false);
              setError(null);
            }}
            disabled={pending}
            className={dangerBtn}
          >
            Delete
          </button>
        )}
      </div>
      {error && (
        <p role="alert" className="rounded-lg border border-red-400/30 bg-red-400/10 px-3 py-1.5 text-xs text-red-200">
          {error.message}
          {error.conflict ? " — reload the page to get the latest state, then try again." : ""}
        </p>
      )}
    </div>
  );
}
