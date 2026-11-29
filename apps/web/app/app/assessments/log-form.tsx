"use client";

import { useRef, useState, useTransition } from "react";
import type { AssessmentProtocol } from "@/lib/api";
import { logResult, type ActionError } from "./actions";

const inputClass =
  "w-full rounded-lg border border-white/15 bg-background px-3 py-2 text-sm text-foreground placeholder:text-muted/50 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime";
const primaryBtn =
  "rounded-xl bg-lime px-4 py-2 text-sm font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50";

/**
 * Log one assessment result. The value input's range and unit follow the
 * selected protocol (min–max + metric come from the live catalog); "fatigued"
 * is recorded in conditions and may weaken later comparisons — the API says so.
 */
export function LogResultForm({ protocols, defaultDate }: { protocols: AssessmentProtocol[]; defaultDate: string }) {
  const [error, setError] = useState<ActionError | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();
  const [selected, setSelected] = useState<AssessmentProtocol>(protocols[0]!);
  const formRef = useRef<HTMLFormElement>(null);

  const submit = (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const fd = new FormData(e.currentTarget);
    setError(null);
    setNotice(null);
    startTransition(async () => {
      const res = await logResult({
        protocol: fd.get("protocol"),
        value: fd.get("value"),
        local_date: fd.get("local_date"),
        fatigued: fd.get("fatigued") === "on",
        notes: fd.get("notes"),
      });
      if (res.ok) {
        setNotice(`Saved ${res.value.value} ${res.value.metric} for ${res.value.local_date}.`);
        formRef.current?.reset();
      } else {
        setError(res.error);
      }
    });
  };

  const changeProtocol = (code: string) => {
    const p = protocols.find((x) => x.code === code);
    if (p) setSelected(p);
  };

  return (
    <section aria-labelledby="log-result-heading" className="rounded-2xl border border-white/10 bg-surface/70 p-5">
      <h2 id="log-result-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
        Log a result
      </h2>
      <form ref={formRef} onSubmit={submit} className="mt-4 flex flex-col gap-3">
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
          <div>
            <label htmlFor="ar-protocol" className="sr-only">
              Protocol
            </label>
            <select
              id="ar-protocol"
              name="protocol"
              value={selected.code}
              onChange={(e) => changeProtocol(e.target.value)}
              className={inputClass}
            >
              {protocols.map((p) => (
                <option key={p.code} value={p.code}>
                  {p.name}
                </option>
              ))}
            </select>
          </div>
          <div>
            <label htmlFor="ar-value" className="sr-only">
              Value ({selected.metric})
            </label>
            <input
              id="ar-value"
              name="value"
              type="number"
              required
              min={selected.min}
              max={selected.max}
              step="any"
              placeholder={`${selected.min}–${selected.max} ${selected.metric}`}
              className={inputClass}
            />
          </div>
          <div>
            <label htmlFor="ar-date" className="sr-only">
              Date
            </label>
            <input id="ar-date" name="local_date" type="date" required defaultValue={defaultDate} className={inputClass} />
          </div>
        </div>
        <div>
          <label htmlFor="ar-notes" className="sr-only">
            Notes (optional)
          </label>
          <input
            id="ar-notes"
            name="notes"
            type="text"
            maxLength={500}
            placeholder="Notes (optional — e.g. after a night shift)"
            className={inputClass}
          />
        </div>
        <div className="flex flex-wrap items-center gap-3">
          <label htmlFor="ar-fatigued" className="flex items-center gap-1.5 text-xs font-bold text-muted">
            <input id="ar-fatigued" name="fatigued" type="checkbox" className="accent-lime" />
            Recorded while fatigued
          </label>
          <button type="submit" disabled={pending} className={primaryBtn}>
            {pending ? "Saving…" : "Save result"}
          </button>
        </div>
      </form>
      <p className="mt-2 text-xs text-muted">
        {selected.name}: {selected.instructions} Range {selected.min}–{selected.max} {selected.metric};{" "}
        {selected.direction === "higher" ? "higher is better" : "lower is better"}. Fatigued results are kept but flagged, so
        comparisons stay honest.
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
