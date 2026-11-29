"use client";

import { useId, useState, useTransition } from "react";
import { APP_ROLES, type AdminRoleResult, type AppRole } from "@/lib/api";
import { setUserRole, type ActionError } from "../../actions";

const ROLE_DESCRIPTIONS: Record<AppRole, string> = {
  member: "Revokes every elevated role — the account keeps regular member access only.",
  trainer: "Grants the trainer role — can invite and view linked clients (aggregate counts only).",
  admin: "Grants full administration access — every admin endpoint and action.",
  support: "Grants the support role.",
};

/**
 * Role grant/revoke form. Selecting 'admin' requires an explicit confirmation
 * checkbox before the submit button enables. Errors are shown verbatim —
 * including the 409 the API returns when a change would remove the last admin
 * and the 401 it returns when the admin session is older than 15 minutes.
 */
export function RoleForm({ userId, currentRoles }: { userId: string; currentRoles: AppRole[] }) {
  const selectId = useId();
  const confirmId = useId();
  const [role, setRole] = useState<AppRole>("member");
  const [confirmed, setConfirmed] = useState(false);
  const [error, setError] = useState<ActionError | null>(null);
  const [result, setResult] = useState<AdminRoleResult | null>(null);
  const [pending, startTransition] = useTransition();

  const needsConfirm = role === "admin";
  const canSubmit = !pending && (!needsConfirm || confirmed);

  const submit = () => {
    if (!canSubmit) return;
    setError(null);
    startTransition(async () => {
      const res = await setUserRole(userId, role);
      if (res.ok) {
        setResult(res.value);
        setError(null);
      } else {
        setResult(null);
        setError(res.error);
      }
    });
  };

  return (
    <section aria-labelledby="role-heading" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
      <h2 id="role-heading" className="text-xl font-bold">
        Roles
      </h2>
      <p className="mt-1 text-sm text-muted">
        Granting a role adds it to the account; choosing <span className="font-mono">member</span> revokes every elevated
        role. Every change is recorded in the audit log, and the API requires a sign-in from the last 15 minutes.
      </p>

      <div className="mt-3 flex flex-wrap gap-2" aria-label="Current roles">
        {currentRoles.length === 0 ? (
          <span className="rounded-full bg-white/10 px-3 py-1 text-xs font-bold text-muted">member (no elevated roles)</span>
        ) : (
          currentRoles.map((r) => (
            <span key={r} className="rounded-full border border-lime/40 bg-lime/10 px-3 py-1 text-xs font-bold text-lime">
              {r}
            </span>
          ))
        )}
      </div>

      <div className="mt-4 flex flex-col gap-2">
        <label htmlFor={selectId} className="text-sm text-muted">
          Role to apply
        </label>
        <select
          id={selectId}
          value={role}
          onChange={(e) => {
            setRole(e.target.value as AppRole);
            setConfirmed(false);
          }}
          className="w-full max-w-xs rounded-2xl border border-white/15 bg-background px-4 py-2.5 text-sm text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
        >
          {APP_ROLES.map((r) => (
            <option key={r} value={r}>
              {r}
            </option>
          ))}
        </select>
        <p className="text-xs text-muted">{ROLE_DESCRIPTIONS[role]}</p>
      </div>

      {needsConfirm && (
        <div className="mt-4 flex items-start gap-3 rounded-2xl border border-red-400/30 bg-red-400/10 p-4">
          <input
            id={confirmId}
            type="checkbox"
            checked={confirmed}
            onChange={(e) => setConfirmed(e.target.checked)}
            className="mt-0.5 h-4 w-4 accent-lime"
          />
          <label htmlFor={confirmId} className="text-sm text-red-200">
            I understand this grants <strong>full administration access</strong> to this account — including reading the user
            list, the audit log and changing other accounts&apos; roles.
          </label>
        </div>
      )}

      <button
        type="button"
        onClick={submit}
        disabled={!canSubmit}
        className="mt-4 rounded-2xl bg-lime px-5 py-2.5 text-sm font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-40"
      >
        {pending ? "Applying…" : role === "member" ? "Revoke all elevated roles" : `Grant ${role}`}
      </button>
      {needsConfirm && !confirmed && (
        <p className="mt-2 text-xs text-muted">The button stays disabled until you confirm the admin grant.</p>
      )}

      {result && (
        <div className="mt-4 rounded-2xl border border-lime/30 bg-background/60 p-4" aria-live="polite">
          <p className="text-sm font-bold text-lime">Role change applied</p>
          <p className="mt-1 text-xs text-muted">
            Roles now: {result.roles.length === 0 ? "member (no elevated roles)" : result.roles.join(", ")}
          </p>
        </div>
      )}

      {error && (
        <div role="alert" className="mt-4 rounded-2xl border border-red-400/30 bg-red-400/10 px-5 py-4 text-sm text-red-200">
          <p className="font-bold">
            {error.reauthRequired ? "Recent sign-in required" : error.conflict ? "Change rejected" : error.accessDenied ? "Admin access required" : "Role change failed"}
          </p>
          <p className="mt-1">{error.message}</p>
          {error.reauthRequired && (
            <p className="mt-2 text-muted">
              Role changes require a sign-in from the last 15 minutes. Sign out and back in with the admin account, then try
              again.
            </p>
          )}
          {error.conflict && (
            <p className="mt-2 text-muted">
              The API refused this change — removing the last admin role is not permitted. Grant admin to another account
              first.
            </p>
          )}
        </div>
      )}
    </section>
  );
}
