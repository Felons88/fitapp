import { cookies } from "next/headers";
import { decodeSessionEmail } from "@/lib/data";

const SESSION_COOKIE = "session";

/**
 * Account dropdown for the app top bar. The email comes from the session JWT
 * payload (display only — the API still verifies the token). Sign-out posts to
 * the /app/signout route handler, which clears the cookie and redirects home.
 * Rendered inside a Suspense boundary by the layout.
 */
export async function AccountMenu() {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  const email = decodeSessionEmail(token);

  if (!token) {
    return (
      <span className="rounded-lg border border-white/15 px-3 py-1.5 text-xs font-bold text-muted/70" title="No active session">
        Not signed in
      </span>
    );
  }

  return (
    <details className="group relative">
      <summary
        aria-label="Account menu"
        className="flex cursor-pointer list-none items-center gap-2 rounded-lg border border-white/15 px-3 py-1.5 text-sm font-bold transition-colors hover:bg-surface focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime [&::-webkit-details-marker]:hidden"
      >
        <span aria-hidden className="grid h-6 w-6 place-items-center rounded-full bg-lime/20 text-xs font-black text-lime">
          {email ? email[0]!.toUpperCase() : "?"}
        </span>
        <span className="max-w-40 truncate">{email ?? "Account"}</span>
        <svg aria-hidden viewBox="0 0 24 24" className="h-3 w-3 text-muted transition-transform group-open:rotate-180" fill="none" stroke="currentColor" strokeWidth="3" strokeLinecap="round">
          <path d="M6 9l6 6 6-6" />
        </svg>
      </summary>
      <div className="absolute right-0 z-50 mt-2 w-56 rounded-xl border border-white/10 bg-surface p-2 shadow-xl shadow-black/40">
        {email && <p className="truncate px-3 py-2 text-xs text-muted">{email}</p>}
        <form method="post" action="/app/signout">
          <button
            type="submit"
            className="w-full rounded-lg px-3 py-2 text-left text-sm font-bold text-foreground transition-colors hover:bg-background focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
          >
            Sign out
          </button>
        </form>
      </div>
    </details>
  );
}
