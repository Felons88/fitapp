"use client";

import { useId, useState, useTransition } from "react";
import type { DeletionStatus } from "@/lib/api";
import { DELETION_CONFIRMATION, deletionConfirmed } from "@/lib/api";
import { requestAccountDeletion, type ActionError } from "./actions";

const STATUS_LABELS: Record<DeletionStatus["status"], string> = {
  tombstoned: "Account tombstoned — deletion queued",
  processing: "Deletion in progress",
  completed: "Deletion completed",
  failed: "Deletion failed — contact support",
};

export function DeleteSection() {
  const inputId = useId();
  const [confirmText, setConfirmText] = useState("");
  const [status, setStatus] = useState<DeletionStatus | null>(null);
  const [error, setError] = useState<ActionError | null>(null);
  const [pending, startTransition] = useTransition();

  const confirmed = deletionConfirmed(confirmText);

  const submit = () => {
    if (!confirmed) return;
    setError(null);
    startTransition(async () => {
      const res = await requestAccountDeletion(confirmText);
      if (res.ok) {
        setStatus(res.value);
        setError(null);
      } else {
        setError(res.error);
      }
    });
  };

  return (
    <section aria-labelledby="delete-heading" className="rounded-2xl border border-red-400/30 bg-surface/70 p-6">
      <h2 id="delete-heading" className="text-xl font-bold text-red-300">
        Delete account
      </h2>
      <p className="mt-1 text-sm text-muted">
        Permanently deletes your RepSense account and all associated data — workouts, sets, rep events, coach memory, consent history
        and uploaded media. <strong className="text-foreground">This cannot be undone.</strong> Active subscriptions are cancelled and
        remaining entitlements are forfeited.
      </p>

      {status ? (
        <div className="mt-4 rounded-2xl border border-lime/30 bg-background/60 p-5" aria-live="polite">
          <p className="text-sm font-bold text-lime">{STATUS_LABELS[status.status]}</p>
          <dl className="mt-2 grid gap-1 text-xs text-muted">
            <div className="flex gap-2">
              <dt>Request</dt>
              <dd className="font-mono">{status.id}</dd>
            </div>
            <div className="flex gap-2">
              <dt>Requested</dt>
              <dd>{new Date(status.requested_at).toLocaleString()}</dd>
            </div>
          </dl>
          <p className="mt-3 text-sm text-muted">
            You will be signed out on your next visit. Your data is tombstoned immediately and permanently removed once processing completes.
          </p>
        </div>
      ) : (
        <>
          <div className="mt-4 flex flex-col gap-2">
            <label htmlFor={inputId} className="text-sm text-muted">
              Type <span className="font-mono font-bold text-foreground">{DELETION_CONFIRMATION}</span> to confirm
            </label>
            <input
              id={inputId}
              type="text"
              value={confirmText}
              onChange={(e) => setConfirmText(e.target.value)}
              autoComplete="off"
              spellCheck={false}
              className="w-full max-w-xs rounded-2xl border border-white/15 bg-background px-4 py-2.5 font-mono text-sm text-foreground placeholder:text-muted/50 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
              placeholder={DELETION_CONFIRMATION}
            />
          </div>
          <button
            type="button"
            onClick={submit}
            disabled={!confirmed || pending}
            aria-describedby={!confirmed ? `${inputId}-hint` : undefined}
            className="mt-3 rounded-2xl bg-red-400 px-5 py-2.5 text-sm font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-red-300 disabled:cursor-not-allowed disabled:opacity-40"
          >
            {pending ? "Deleting…" : "Permanently delete my account"}
          </button>
          {!confirmed && (
            <p id={`${inputId}-hint`} className="mt-2 text-xs text-muted">
              The delete button stays disabled until you type the confirmation text.
            </p>
          )}

          {error && (
            <div role="alert" className="mt-4 rounded-2xl border border-red-400/30 bg-red-400/10 px-5 py-4 text-sm text-red-200">
              <p className="font-bold">{error.reauthRequired ? "Recent sign-in required" : "Deletion failed"}</p>
              <p className="mt-1">{error.message}</p>
              {error.reauthRequired && (
                <p className="mt-2 text-muted">
                  For your protection, account deletion requires a sign-in from the last 15 minutes. Sign out and back in, then try
                  again.
                </p>
              )}
            </div>
          )}
        </>
      )}
    </section>
  );
}
