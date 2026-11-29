"use client";

import { useState, useTransition } from "react";
import { deleteResult } from "./actions";

const dangerBtn =
  "rounded-lg border border-red-400/40 px-2.5 py-1 text-xs font-bold text-red-300 transition-colors hover:bg-red-400/10 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-red-300 disabled:cursor-not-allowed disabled:opacity-50";

/**
 * Per-row delete on a logged result. Explicit window.confirm before the
 * irreversible DELETE; a 404 (already gone) is treated as done — the row
 * disappears on the refreshed render either way.
 */
export function DeleteResultButton({ resultId, label }: { resultId: string; label: string }) {
  const [error, setError] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();

  const remove = () => {
    if (!window.confirm(`Delete the ${label} result? This can't be undone.`)) return;
    setError(null);
    startTransition(async () => {
      const res = await deleteResult(resultId);
      if (!res.ok && res.error.status !== 404) setError(res.error.message);
    });
  };

  return (
    <span className="inline-flex flex-col items-end gap-1">
      <button type="button" onClick={remove} disabled={pending} className={dangerBtn}>
        {pending ? "Deleting…" : "Delete"}
      </button>
      {error && (
        <span role="alert" className="text-xs text-red-300">
          {error}
        </span>
      )}
    </span>
  );
}
