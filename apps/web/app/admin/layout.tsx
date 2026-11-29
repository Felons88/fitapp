import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { AdminNav } from "./_components/admin-nav";
import { AdminAccessRequired, AdminLoading } from "./_components/states";

export const metadata: Metadata = {
  title: { default: "Administration", template: "%s — RepSense AI admin" },
  description: "RepSense operations console: live counts, users, deletion requests and the audit trail.",
  robots: { index: false, follow: false },
};

/** Verified admin session cookie, set by the admin sign-in flow and gated by proxy.ts. */
const ADMIN_COOKIE = "rs_admin";

/**
 * Access gate: the proxy middleware rejects requests without a verified admin
 * JWT, and every admin API call re-checks the role server-side — but when the
 * cookie is absent or expired we render an honest access notice instead of
 * letting each page fail independently.
 */
async function AdminGate({ children }: { children: React.ReactNode }) {
  const token = (await cookies()).get(ADMIN_COOKIE)?.value;
  if (!token) return <AdminAccessRequired />;
  return <>{children}</>;
}

/**
 * Admin console shell: skip link, a slim top bar with the RepSense mark, and the
 * admin sub-nav (Overview / Users / Deletions / Audit log). Mirrors the settings
 * shell at app/settings/layout.tsx; pages render inside <main id="main">.
 */
export default function AdminLayout({ children }: LayoutProps<"/admin">) {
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
            href="/admin"
            className="flex items-center gap-2.5 rounded-lg focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
            aria-label="RepSense AI administration"
          >
            <span aria-hidden className="grid h-7 w-7 place-items-center rounded-lg bg-lime text-sm font-black text-background">
              R
            </span>
            <span className="text-base font-extrabold italic">
              RepSense <span className="text-lime">AI</span>
            </span>
            <span className="rounded-full border border-white/15 px-2 py-0.5 text-xs font-bold uppercase tracking-widest text-muted">
              admin
            </span>
          </Link>
          {/* usePathname() in AdminNav is request-time, so it streams in behind
              Suspense — required for dynamic routes under Cache Components. */}
          <Suspense fallback={<span className="h-9 w-64 animate-pulse rounded-lg bg-surface/40" aria-hidden />}>
            <AdminNav />
          </Suspense>
        </div>
      </header>

      <main id="main" className="mx-auto w-full max-w-6xl flex-1 px-4 py-8 sm:px-6">
        <Suspense fallback={<AdminLoading label="Verifying admin access" />}>
          <AdminGate>{children}</AdminGate>
        </Suspense>
      </main>
    </div>
  );
}
