"use client";

import { useState, useTransition } from "react";
import type { DataExport } from "@/lib/api";
import { exportMyData } from "./actions";

const SECTION_LABELS: Record<string, string> = {
  profile: "Profile",
  workouts: "Workouts",
  sets: "Sets",
  rep_events: "Rep events",
  consents: "Consent history",
  entitlement: "Entitlements",
  usage: "Usage records",
};

export function ExportSection() {
  const [result, setResult] = useState<DataExport | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();

  const run = () => {
    setError(null);
    setResult(null);
    startTransition(async () => {
      const res = await exportMyData();
      if (res.ok) setResult(res.value);
      else setError(res.error.message);
    });
  };

  const download = () => {
    if (!result) return;
    const blob = new Blob([JSON.stringify(result, null, 2)], { type: "application/json" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = "repsense-export.json";
    a.click();
    URL.revokeObjectURL(url);
  };

  return (
    <section aria-labelledby="export-heading" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
      <h2 id="export-heading" className="text-xl font-bold">
        Export my data
      </h2>
      <p className="mt-1 text-sm text-muted">
        Downloads a JSON document containing your profile, workouts, sets, rep events, consent history, entitlements and usage records.
      </p>

      <div className="mt-4 flex flex-wrap items-center gap-3">
        <button
          type="button"
          onClick={run}
          disabled={pending}
          className="rounded-2xl bg-lime px-5 py-2.5 text-sm font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50"
        >
          {pending ? "Preparing export…" : "Export my data"}
        </button>
        {result && (
          <button
            type="button"
            onClick={download}
            className="rounded-2xl border border-lime/50 px-5 py-2.5 text-sm font-bold text-lime transition-colors hover:bg-lime/10 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
          >
            Download JSON
          </button>
        )}
      </div>

      {error && (
        <p role="alert" className="mt-4 rounded-2xl border border-red-400/30 bg-red-400/10 px-5 py-3 text-sm text-red-200">
          {error}
        </p>
      )}

      {result && (
        <div className="mt-4 rounded-2xl border border-lime/30 bg-background/60 p-5" aria-live="polite">
          <p className="text-sm font-bold text-lime">Export ready</p>
          <p className="mt-1 text-xs text-muted">Generated {new Date(result.exported_at).toLocaleString()}</p>
          <dl className="mt-3 grid grid-cols-2 gap-x-6 gap-y-1 text-sm sm:grid-cols-3">
            {Object.entries(SECTION_LABELS).map(([key, label]) => {
              const rows = result[key as keyof DataExport];
              const count = Array.isArray(rows) ? rows.length : 0;
              return (
                <div key={key} className="flex items-baseline justify-between gap-2">
                  <dt className="text-muted">{label}</dt>
                  <dd className="font-mono text-foreground">{count}</dd>
                </div>
              );
            })}
          </dl>
        </div>
      )}
    </section>
  );
}
