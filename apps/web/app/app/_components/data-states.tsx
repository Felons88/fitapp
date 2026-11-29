/**
 * Shared honest states for the app shell: signed-out notice, API failure
 * notice and loading skeletons. Mirrors the privacy-center pattern.
 */

export function SignInRequired() {
  return (
    <section aria-labelledby="signed-out" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
      <h2 id="signed-out" className="text-xl font-bold">
        Sign in required
      </h2>
      <p className="mt-2 text-sm text-muted">
        This page shows data attached to your account, so it needs an active session. There is no public sign-in flow in this
        alpha yet — if you reached this page, your session has expired or was never created. Use the app to sign in, then return
        here.
      </p>
    </section>
  );
}

export function ApiDown({ message }: { message: string }) {
  return (
    <section role="alert" className="rounded-2xl border border-red-400/30 bg-red-400/10 p-6">
      <h2 className="text-xl font-bold text-red-300">Service unavailable</h2>
      <p className="mt-2 text-sm text-red-200">{message}</p>
      <p className="mt-2 text-sm text-muted">Your data is unchanged. Reload the page to try again.</p>
    </section>
  );
}

/** Per-card honest failure state when one endpoint fails but others loaded. */
export function CardError() {
  return <p className="text-sm text-muted">Couldn&apos;t load this card — reload to try again.</p>;
}

export function LoadingCards({ count = 4, label = "Loading" }: { count?: number; label?: string }) {
  return (
    <div className="grid grid-cols-1 gap-4 sm:grid-cols-2" aria-busy="true" aria-label={label}>
      {Array.from({ length: count }, (_, i) => (
        <div key={i} className="h-28 animate-pulse rounded-2xl border border-white/10 bg-surface/40" />
      ))}
    </div>
  );
}
