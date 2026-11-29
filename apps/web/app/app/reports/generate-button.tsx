"use client";

import { useState, useTransition } from "react";
import { generateReport } from "./actions";

/**
 * Manual trigger for the deterministic weekly report (last completed ISO week).
 * The result page re-renders from the action's refresh — errors surface inline.
 */
export function GenerateReportButton() {
  const [error, setError] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();

  const run = () => {
    setError(null);
    startTransition(async () => {
      const res = await generateReport();
      if (!res.ok) setError(res.error.message);
    });
  };

  return (
    <div>
      <button
        type="button"
        onClick={run}
        disabled={pending}
        className="rounded-xl border border-lime/50 px-4 py-2 text-sm font-bold text-lime transition-colors hover:bg-lime/10 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50"
      >
        {pending ? "Generating…" : "Generate last week's report"}
      </button>
      {error && (
        <p role="alert" className="mt-2 rounded-xl border border-red-400/30 bg-red-400/10 px-4 py-2 text-sm text-red-200">
          {error}
        </p>
      )}
    </div>
  );
}
