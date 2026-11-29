/**
 * Shared honest states for the trainer portal (F49). No fabricated data is ever
 * rendered: a missing session, an account without the trainer role or a link the
 * API refuses to show all surface the access panel; an unreachable API shows the
 * failure panel; empty result sets say so.
 */

export function TrainerAccessRequired({ detail }: { detail?: string }) {
  return (
    <section aria-labelledby="trainer-denied" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
      <h2 id="trainer-denied" className="text-xl font-bold">
        Trainer portal requires a trainer account
      </h2>
      <p className="mt-2 text-sm text-muted">
        Sign in with an account that has the trainer role to use this portal. The API rejected the credential attached to
        this session — either it is expired, the account lacks the trainer role, or no session exists.
      </p>
      {detail && <p className="mt-2 text-xs text-muted">API response: {detail}</p>}
      <p className="mt-3 text-sm text-muted">
        Nothing on this page can be shown or changed until then — every client link and figure here comes from the live
        trainer API.
      </p>
    </section>
  );
}

export function TrainerApiDown({ message }: { message: string }) {
  return (
    <section role="alert" className="rounded-2xl border border-red-400/30 bg-red-400/10 p-6">
      <h2 className="text-xl font-bold text-red-300">Trainer service unavailable</h2>
      <p className="mt-2 text-sm text-red-200">{message}</p>
      <p className="mt-2 text-sm text-muted">No trainer action was taken. Reload the page to try again.</p>
    </section>
  );
}

export function TrainerLoading({ count = 3, label = "Loading trainer data" }: { count?: number; label?: string }) {
  return (
    <div className="flex flex-col gap-4" aria-busy="true" aria-label={label}>
      {Array.from({ length: count }, (_, i) => (
        <div key={i} className="h-28 animate-pulse rounded-2xl border border-white/10 bg-surface/40" />
      ))}
    </div>
  );
}

export function TrainerEmpty({ title, children }: { title: string; children?: React.ReactNode }) {
  return (
    <section className="rounded-2xl border border-white/10 bg-surface/70 p-6">
      <p className="text-sm font-bold">{title}</p>
      {children ? <div className="mt-1 text-sm text-muted">{children}</div> : null}
    </section>
  );
}
