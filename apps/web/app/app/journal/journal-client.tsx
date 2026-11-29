"use client";

import { useRef, useState, useTransition } from "react";
import { JOURNAL_ENTRY_KINDS, type JournalEntry } from "@/lib/api";
import { createEntry, deleteEntry, updateEntry, type ActionError } from "./actions";

const inputClass =
  "w-full rounded-lg border border-white/15 bg-background px-3 py-2 text-sm text-foreground placeholder:text-muted/50 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime";
const primaryBtn =
  "rounded-xl bg-lime px-4 py-2 text-sm font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50";
const ghostBtn =
  "rounded-xl border border-white/15 px-4 py-2 text-sm font-bold text-muted transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50";
const dangerBtn =
  "rounded-xl border border-red-400/40 px-4 py-2 text-sm font-bold text-red-300 transition-colors hover:bg-red-400/10 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-red-300 disabled:cursor-not-allowed disabled:opacity-50";

function ErrorNote({ error }: { error: ActionError }) {
  return (
    <p role="alert" className="mt-3 rounded-xl border border-red-400/30 bg-red-400/10 px-4 py-2 text-sm text-red-200">
      {error.message}
      {error.conflict ? " — reload the page to get the latest version, then try again." : ""}
    </p>
  );
}

/**
 * Create form: date, entry kind and body. `today` comes from the server so the
 * default date never differs between server render and hydration.
 */
export function JournalCreateForm({ today }: { today: string }) {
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
      const res = await createEntry({
        local_date: fd.get("local_date"),
        body: fd.get("body"),
        entry_kind: fd.get("entry_kind"),
      });
      if (res.ok) {
        setNotice("Entry saved — it's private to your account.");
        formRef.current?.reset();
      } else {
        setError(res.error);
      }
    });
  };

  return (
    <section aria-labelledby="new-entry-heading" className="rounded-2xl border border-white/10 bg-surface/70 p-5">
      <h2 id="new-entry-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
        New entry
      </h2>
      <form ref={formRef} onSubmit={submit} className="mt-4 flex flex-col gap-3">
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
          <div>
            <label htmlFor="journal-date" className="mb-1 block text-xs font-bold text-muted">
              Date
            </label>
            <input id="journal-date" name="local_date" type="date" required defaultValue={today} className={inputClass} />
          </div>
          <div>
            <label htmlFor="journal-kind" className="mb-1 block text-xs font-bold text-muted">
              Kind
            </label>
            <select id="journal-kind" name="entry_kind" defaultValue="written" className={inputClass}>
              {JOURNAL_ENTRY_KINDS.map((k) => (
                <option key={k} value={k}>
                  {k}
                </option>
              ))}
            </select>
          </div>
        </div>
        <div>
          <label htmlFor="journal-body" className="mb-1 block text-xs font-bold text-muted">
            Entry
          </label>
          <textarea
            id="journal-body"
            name="body"
            required
            rows={5}
            maxLength={10_000}
            placeholder="How did training feel today?"
            className={inputClass}
          />
        </div>
        <div className="flex items-center gap-3">
          <button type="submit" disabled={pending} className={primaryBtn}>
            {pending ? "Saving…" : "Save entry"}
          </button>
        </div>
      </form>
      {notice && (
        <p aria-live="polite" className="mt-3 rounded-xl border border-lime/30 bg-lime/10 px-4 py-2 text-sm text-lime">
          {notice}
        </p>
      )}
      {error && <ErrorNote error={error} />}
    </section>
  );
}

/**
 * One journal entry with edit + delete. Edit sends the rendered `version` as
 * If-Match — a 409 conflict means the entry changed since the page loaded and
 * we surface that rather than silently overwriting. Delete is a two-step
 * explicit confirmation.
 */
export function JournalEntryControls({ entry }: { entry: JournalEntry }) {
  const [editing, setEditing] = useState(false);
  const [confirming, setConfirming] = useState(false);
  const [draft, setDraft] = useState(entry.body);
  const [error, setError] = useState<ActionError | null>(null);
  const [pending, startTransition] = useTransition();

  const startEdit = () => {
    setDraft(entry.body);
    setEditing(true);
    setConfirming(false);
    setError(null);
  };

  const saveEdit = () => {
    setError(null);
    startTransition(async () => {
      const res = await updateEntry({ id: entry.id, version: entry.version, body: draft });
      if (res.ok) setEditing(false);
      else setError(res.error);
    });
  };

  const runDelete = () => {
    setError(null);
    startTransition(async () => {
      const res = await deleteEntry({ id: entry.id, version: entry.version });
      if (!res.ok) {
        setError(res.error);
        setConfirming(false);
      }
    });
  };

  return (
    <article className="rounded-2xl border border-white/10 bg-surface/70 p-5">
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <p className="text-sm font-extrabold">{entry.local_date}</p>
        <div className="flex items-center gap-2">
          <span className="rounded-full bg-white/10 px-2.5 py-0.5 text-xs font-bold text-muted">{entry.entry_kind}</span>
          <span className="text-xs text-muted">v{entry.version}</span>
        </div>
      </div>

      {editing ? (
        <div className="mt-3">
          <label htmlFor={`edit-${entry.id}`} className="sr-only">
            Edit entry for {entry.local_date}
          </label>
          <textarea
            id={`edit-${entry.id}`}
            value={draft}
            onChange={(e) => setDraft(e.target.value)}
            rows={6}
            maxLength={10_000}
            className={inputClass}
          />
          <div className="mt-3 flex gap-2">
            <button type="button" onClick={saveEdit} disabled={pending || draft.trim().length === 0} className={primaryBtn}>
              {pending ? "Saving…" : "Save changes"}
            </button>
            <button type="button" onClick={() => setEditing(false)} disabled={pending} className={ghostBtn}>
              Cancel
            </button>
          </div>
        </div>
      ) : (
        <>
          <p className="mt-3 whitespace-pre-wrap text-sm">{entry.body}</p>
          {entry.ai_summary !== null && (
            <div className="mt-3 rounded-xl border border-white/10 bg-background/40 px-4 py-3">
              <p className="text-xs font-bold uppercase tracking-widest text-muted">Summary</p>
              <p className="mt-1 text-sm">{entry.ai_summary}</p>
              <p className="mt-1 text-xs text-muted/70">
                Source: {entry.ai_summary_source === "ai_assisted" ? "AI-assisted" : "generated locally (sandbox)"} — not your words.
              </p>
            </div>
          )}
        </>
      )}

      {error && <ErrorNote error={error} />}

      {!editing && (
        <div className="mt-4 flex flex-wrap items-center gap-2">
          <button type="button" onClick={startEdit} disabled={pending} className={ghostBtn}>
            Edit
          </button>
          {confirming ? (
            <>
              <span className="text-xs text-red-300">Delete this entry? This can&apos;t be undone.</span>
              <button type="button" onClick={runDelete} disabled={pending} className={dangerBtn}>
                {pending ? "Deleting…" : "Confirm delete"}
              </button>
              <button type="button" onClick={() => setConfirming(false)} disabled={pending} className={ghostBtn}>
                Keep
              </button>
            </>
          ) : (
            <button type="button" onClick={() => setConfirming(true)} disabled={pending} className={dangerBtn}>
              Delete
            </button>
          )}
        </div>
      )}
    </article>
  );
}
