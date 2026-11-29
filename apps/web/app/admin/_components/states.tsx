import Link from "next/link";

/**
 * Shared honest states for the admin console (F50). No fabricated data is ever
 * rendered: a missing or rejected admin credential shows the access panel, an
 * unreachable API shows the failure panel, and empty result sets say so.
 */

export function AdminAccessRequired({ detail }: { detail?: string }) {
  return (
    <section aria-labelledby="admin-denied" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
      <h2 id="admin-denied" className="text-xl font-bold">
        Admin access required
      </h2>
      <p className="mt-2 text-sm text-muted">
        Sign in with an admin account to use the administration console. The admin API rejected the credential attached to this
        session — either it is expired, it lacks the admin role, or no admin session exists.
      </p>
      {detail && <p className="mt-2 text-xs text-muted">API response: {detail}</p>}
      <p className="mt-3 text-sm text-muted">
        Nothing on this page can be shown or changed until then — every figure and action here comes from the live admin API.
      </p>
    </section>
  );
}

export function AdminApiDown({ message }: { message: string }) {
  return (
    <section role="alert" className="rounded-2xl border border-red-400/30 bg-red-400/10 p-6">
      <h2 className="text-xl font-bold text-red-300">Admin service unavailable</h2>
      <p className="mt-2 text-sm text-red-200">{message}</p>
      <p className="mt-2 text-sm text-muted">No admin action was taken. Reload the page to try again.</p>
    </section>
  );
}

export function AdminLoading({ count = 3, label = "Loading admin data" }: { count?: number; label?: string }) {
  return (
    <div className="flex flex-col gap-4" aria-busy="true" aria-label={label}>
      {Array.from({ length: count }, (_, i) => (
        <div key={i} className="h-28 animate-pulse rounded-2xl border border-white/10 bg-surface/40" />
      ))}
    </div>
  );
}

export function AdminEmpty({ title, children }: { title: string; children?: React.ReactNode }) {
  return (
    <section className="rounded-2xl border border-white/10 bg-surface/70 p-6">
      <p className="text-sm font-bold">{title}</p>
      {children ? <div className="mt-1 text-sm text-muted">{children}</div> : null}
    </section>
  );
}

const linkClass =
  "rounded-lg border border-white/15 px-4 py-2 text-sm font-bold text-muted transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime";
const disabledClass = "cursor-not-allowed rounded-lg border border-white/10 px-4 py-2 text-sm font-bold text-muted/40";

/**
 * Previous/Next page controls for admin tables. Plain links so pagination works
 * without client JS; a direction renders disabled instead of navigating when
 * there is no page to go to.
 */
export function PageControls({
  page,
  hasPrev,
  hasNext,
  hrefFor,
  label,
}: {
  page: number;
  hasPrev: boolean;
  hasNext: boolean;
  hrefFor: (page: number) => string;
  label: string;
}) {
  return (
    <nav aria-label={label} className="flex items-center justify-between gap-4">
      {hasPrev ? (
        <Link href={hrefFor(page - 1)} className={linkClass}>
          ← Previous
        </Link>
      ) : (
        <span aria-hidden className={disabledClass}>
          ← Previous
        </span>
      )}
      <span className="text-xs text-muted">Page {page}</span>
      {hasNext ? (
        <Link href={hrefFor(page + 1)} className={linkClass}>
          Next →
        </Link>
      ) : (
        <span aria-hidden className={disabledClass}>
          Next →
        </span>
      )}
    </nav>
  );
}
