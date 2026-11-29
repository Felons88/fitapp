"use client";

import { useId, useState, useTransition } from "react";
import { acceptTrainerInvite, endTrainerLink, type ActionError } from "./actions";

function FormError({ error }: { error: ActionError }) {
  return (
    <div role="alert" className="mt-3 rounded-2xl border border-red-400/30 bg-red-400/10 px-5 py-4 text-sm text-red-200">
      <p className="font-bold">
        {error.reauthRequired ? "Sign-in required" : error.conflict ? "Change rejected" : error.accessDenied ? "Not your link" : "Action failed"}
      </p>
      <p className="mt-1">{error.message}</p>
      {error.conflict && (
        <p className="mt-2 text-muted">The link changed state since this page loaded — reload to see its current state.</p>
      )}
    </div>
  );
}

/**
 * Accept-invite form. The optional checkbox grants per-session detail sharing —
 * the client's own consent flag; without it the trainer sees activity counts
 * only. Declining uses the same 'ended' transition and simply keeps the invite
 * as history.
 */
export function AcceptInviteForm({ linkId }: { linkId: string }) {
  const shareId = useId();
  const [shareDetails, setShareDetails] = useState(false);
  const [done, setDone] = useState<string | null>(null);
  const [error, setError] = useState<ActionError | null>(null);
  const [pending, startTransition] = useTransition();

  const run = (action: () => ReturnType<typeof acceptTrainerInvite> | ReturnType<typeof endTrainerLink>, doneText: string) => {
    setError(null);
    startTransition(async () => {
      const res = await action();
      if (res.ok) {
        setDone(doneText);
        setError(null);
      } else {
        setError(res.error);
      }
    });
  };

  if (done) {
    return (
      <div className="mt-3 rounded-2xl border border-lime/30 bg-background/60 p-4" aria-live="polite">
        <p className="text-sm font-bold text-lime">{done}</p>
      </div>
    );
  }

  return (
    <div className="mt-4">
      <div className="flex items-start gap-3 rounded-2xl border border-white/10 bg-background/60 p-4">
        <input
          id={shareId}
          type="checkbox"
          checked={shareDetails}
          onChange={(e) => setShareDetails(e.target.checked)}
          className="mt-0.5 h-4 w-4 accent-lime"
        />
        <label htmlFor={shareId} className="text-sm text-muted">
          Also share <strong className="text-foreground">per-session workout detail</strong> (session titles, times and
          status) with this trainer. Off by default — they see activity counts only. Progress photos and body
          measurements are never shared either way.
        </label>
      </div>

      <div className="mt-3 flex flex-wrap gap-2">
        <button
          type="button"
          onClick={() => run(() => acceptTrainerInvite(linkId, shareDetails), "Invite accepted — your trainer link is active.")}
          disabled={pending}
          className="rounded-2xl bg-lime px-5 py-2.5 text-sm font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-40"
        >
          {pending ? "Working…" : "Accept invite"}
        </button>
        <button
          type="button"
          onClick={() => run(() => endTrainerLink(linkId), "Invite declined — the link is ended.")}
          disabled={pending}
          className="rounded-2xl border border-white/15 px-5 py-2.5 text-sm font-bold text-muted transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-40"
        >
          Decline
        </button>
      </div>

      {error && <FormError error={error} />}
    </div>
  );
}

/**
 * End-relationship form for an active link. Destructive, so the submit button
 * stays disabled until the explicit confirmation checkbox is ticked — the same
 * server-action form convention as the admin role grant.
 */
export function EndLinkForm({ linkId }: { linkId: string }) {
  const confirmId = useId();
  const [confirmed, setConfirmed] = useState(false);
  const [done, setDone] = useState(false);
  const [error, setError] = useState<ActionError | null>(null);
  const [pending, startTransition] = useTransition();

  const submit = () => {
    if (!confirmed || pending) return;
    setError(null);
    startTransition(async () => {
      const res = await endTrainerLink(linkId);
      if (res.ok) {
        setDone(true);
        setError(null);
      } else {
        setError(res.error);
      }
    });
  };

  if (done) {
    return (
      <div className="mt-3 rounded-2xl border border-lime/30 bg-background/60 p-4" aria-live="polite">
        <p className="text-sm font-bold text-lime">Relationship ended — your trainer can no longer see your activity.</p>
      </div>
    );
  }

  return (
    <div className="mt-4">
      <div className="flex items-start gap-3 rounded-2xl border border-red-400/30 bg-red-400/10 p-4">
        <input
          id={confirmId}
          type="checkbox"
          checked={confirmed}
          onChange={(e) => setConfirmed(e.target.checked)}
          className="mt-0.5 h-4 w-4 accent-lime"
        />
        <label htmlFor={confirmId} className="text-sm text-red-200">
          I understand this ends the link — the trainer immediately loses access to my activity counts and any shared
          session detail, and the link can&apos;t be reactivated (a new invite would be needed).
        </label>
      </div>

      <button
        type="button"
        onClick={submit}
        disabled={!confirmed || pending}
        className="mt-3 rounded-2xl bg-red-400 px-5 py-2.5 text-sm font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-red-300 disabled:cursor-not-allowed disabled:opacity-40"
      >
        {pending ? "Ending…" : "End relationship"}
      </button>
      {!confirmed && <p className="mt-2 text-xs text-muted">The button stays disabled until you confirm.</p>}

      {error && <FormError error={error} />}
    </div>
  );
}
