"use client";

import { useId, useState, useTransition } from "react";
import { isUuid, type TrainerLink } from "@/lib/api";
import { inviteClient, type ActionError } from "../actions";

/**
 * Client-invite form. The client id is validated as a UUID before the request
 * leaves the page; the API re-validates it server-side and returns field-level
 * 422s, a 409 when a live link already exists, and 403 for non-trainer callers —
 * all surfaced verbatim below. A successful invite is shown as pending: only the
 * client can activate it.
 */
export function InviteForm() {
  const inputId = useId();
  const [clientId, setClientId] = useState("");
  const [link, setLink] = useState<TrainerLink | null>(null);
  const [error, setError] = useState<ActionError | null>(null);
  const [inputError, setInputError] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();

  const submit = () => {
    const trimmed = clientId.trim();
    if (!isUuid(trimmed)) {
      setInputError("Enter the client's user id as a UUID (e.g. 6f3c2d4a-1111-4222-8333-9a0b1c2d3e4f).");
      return;
    }
    setInputError(null);
    setError(null);
    startTransition(async () => {
      const res = await inviteClient(trimmed);
      if (res.ok) {
        setLink(res.value);
        setError(null);
      } else {
        setLink(null);
        setError(res.error);
      }
    });
  };

  return (
    <section aria-labelledby="invite-heading" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
      <h2 id="invite-heading" className="text-xl font-bold">
        Invite by user id
      </h2>
      <p className="mt-1 text-sm text-muted">
        Paste the client&apos;s RepSense user id (a UUID). They&apos;ll see the invite in their own account and choose
        whether to accept — you can&apos;t activate a link yourself.
      </p>

      {link ? (
        <div className="mt-4 rounded-2xl border border-lime/30 bg-background/60 p-5" aria-live="polite">
          <p className="text-sm font-bold text-lime">Invite sent — pending client acceptance</p>
          <dl className="mt-2 grid gap-1 text-xs text-muted">
            <div className="flex gap-2">
              <dt>Link</dt>
              <dd className="font-mono">{link.id}</dd>
            </div>
            <div className="flex gap-2">
              <dt>Client</dt>
              <dd className="font-mono">{link.client_id}</dd>
            </div>
            <div className="flex gap-2">
              <dt>Status</dt>
              <dd>{link.status} — becomes active only when the client accepts</dd>
            </div>
          </dl>
          <p className="mt-3 text-sm text-muted">
            Until they accept, no activity data is visible for this client. When they do, you&apos;ll see activity
            counts — and session detail only if they enable it.
          </p>
          <button
            type="button"
            onClick={() => {
              setLink(null);
              setClientId("");
            }}
            className="mt-3 rounded-lg border border-white/15 px-4 py-2 text-sm font-bold text-muted transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
          >
            Invite another client
          </button>
        </div>
      ) : (
        <>
          <div className="mt-4 flex flex-col gap-2">
            <label htmlFor={inputId} className="text-sm text-muted">
              Client user id
            </label>
            <input
              id={inputId}
              type="text"
              value={clientId}
              onChange={(e) => setClientId(e.target.value)}
              autoComplete="off"
              spellCheck={false}
              inputMode="text"
              aria-invalid={inputError ? true : undefined}
              aria-describedby={inputError ? `${inputId}-error` : `${inputId}-hint`}
              className="w-full max-w-md rounded-2xl border border-white/15 bg-background px-4 py-2.5 font-mono text-sm text-foreground placeholder:text-muted/50 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
              placeholder="6f3c2d4a-1111-4222-8333-9a0b1c2d3e4f"
            />
            {inputError ? (
              <p id={`${inputId}-error`} role="alert" className="text-xs text-red-300">
                {inputError}
              </p>
            ) : (
              <p id={`${inputId}-hint`} className="text-xs text-muted">
                The client finds this id in their account. It isn&apos;t their email or display name.
              </p>
            )}
          </div>

          <button
            type="button"
            onClick={submit}
            disabled={pending || clientId.trim().length === 0}
            className="mt-4 rounded-2xl bg-lime px-5 py-2.5 text-sm font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-40"
          >
            {pending ? "Sending invite…" : "Send invite"}
          </button>

          {error && (
            <div role="alert" className="mt-4 rounded-2xl border border-red-400/30 bg-red-400/10 px-5 py-4 text-sm text-red-200">
              <p className="font-bold">
                {error.reauthRequired
                  ? "Sign-in required"
                  : error.conflict
                    ? "Invite rejected"
                    : error.accessDenied
                      ? "Trainer access required"
                      : "Invite failed"}
              </p>
              <p className="mt-1">{error.message}</p>
              {error.conflict && (
                <p className="mt-2 text-muted">
                  A pending or active link with this client already exists — check your client list instead of inviting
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
