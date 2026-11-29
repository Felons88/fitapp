import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { ApiError, isTrainerAccessDenied, listTrainerClients } from "@/lib/api";
import { TrainerNav } from "./_components/trainer-nav";
import { TrainerAccessRequired, TrainerApiDown, TrainerLoading } from "./_components/states";

export const metadata: Metadata = {
  title: { default: "Trainer portal", template: "%s — RepSense AI trainer" },
  description: "RepSense trainer portal: invite clients and view their permitted activity.",
  robots: { index: false, follow: false },
};

/** Regular member session cookie — the trainer portal uses user auth, not the admin console's rs_admin cookie. */
const SESSION_COOKIE = "session";

/**
 * Access gate: every page also re-checks the token and the API re-checks the
 * trainer role server-side — but probing the client list here lets the whole
 * portal render one honest access notice (missing/expired session, no trainer
 * role, or a rejected link) instead of letting each page fail independently.
 * When the API itself is unreachable the failure panel is shown; no state is
 * fabricated in either case.
 */
async function TrainerGate({ children }: { children: React.ReactNode }) {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <TrainerAccessRequired />;
  try {
    await listTrainerClients(token);
  } catch (e) {
    if (isTrainerAccessDenied(e)) {
      return <TrainerAccessRequired detail={e instanceof ApiError ? `${e.status} ${e.code}` : undefined} />;
    }
    return <TrainerApiDown message={e instanceof ApiError ? e.message : "The trainer service could not be reached."} />;
  }
  return <>{children}</>;
}

/**
 * Trainer portal shell: skip link, a slim top bar with the RepSense mark and a
 * "trainer" badge, and the trainer sub-nav (Clients / Invite client). Mirrors
 * the admin shell at app/admin/layout.tsx; pages render inside <main id="main">.
 */
export default function TrainerLayout({ children }: LayoutProps<"/trainer">) {
  return (
    <div className="flex min-h-full flex-1 flex-col">
      <a
        href="#main"
        className="sr-only focus:not-sr-only focus:absolute focus:top-4 focus:left-4 focus:z-50 focus:rounded-xl focus:bg-lime focus:px-4 focus:py-2 focus:font-bold focus:text-background focus:outline-none"
      >
        Skip to content
      </a>

      <header className="sticky top-0 z-40 border-b border-white/10 bg-background/90 backdrop-blur">
        <div className="mx-auto flex w-full max-w-6xl flex-wrap items-center justify-between gap-x-6 gap-y-2 px-4 py-2.5 sm:px-6">
          <Link
            href="/trainer"
            className="flex items-center gap-2.5 rounded-lg focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
            aria-label="RepSense AI trainer portal"
          >
            <span aria-hidden className="grid h-7 w-7 place-items-center rounded-lg bg-lime text-sm font-black text-background">
              R
            </span>
            <span className="text-base font-extrabold italic">
              RepSense <span className="text-lime">AI</span>
            </span>
            <span className="rounded-full border border-white/15 px-2 py-0.5 text-xs font-bold uppercase tracking-widest text-muted">
              trainer
            </span>
          </Link>
          {/* usePathname() in TrainerNav is request-time, so it streams in behind
              Suspense — required for dynamic routes under Cache Components. */}
          <Suspense fallback={<span className="h-9 w-48 animate-pulse rounded-lg bg-surface/40" aria-hidden />}>
            <TrainerNav />
          </Suspense>
        </div>
      </header>

      <main id="main" className="mx-auto w-full max-w-6xl flex-1 px-4 py-8 sm:px-6">
        <Suspense fallback={<TrainerLoading label="Verifying trainer access" />}>
          <TrainerGate>{children}</TrainerGate>
        </Suspense>
      </main>
    </div>
  );
}
