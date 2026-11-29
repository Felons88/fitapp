import { Suspense } from "react";
import Link from "next/link";
import type { Metadata } from "next";
import { AppNav } from "./_components/app-nav";
import { AccountMenu } from "./_components/account-menu";

export const metadata: Metadata = {
  title: { default: "App", template: "%s — RepSense AI" },
  description: "Your RepSense training dashboard.",
};

/**
 * Authenticated app shell: compact top bar (logo + account menu) and a left
 * nav. Denser than the marketing site. The account menu reads the session
 * cookie, so it streams in behind its own Suspense boundary — the rest of the
 * shell prerenders into the static shell.
 */
export default function AppLayout({ children }: LayoutProps<"/app">) {
  return (
    <div className="flex min-h-full flex-1 flex-col">
      <a
        href="#main"
        className="sr-only focus:not-sr-only focus:absolute focus:top-4 focus:left-4 focus:z-50 focus:rounded-xl focus:bg-lime focus:px-4 focus:py-2 focus:font-bold focus:text-background focus:outline-none"
      >
        Skip to content
      </a>

      <header className="sticky top-0 z-40 border-b border-white/10 bg-background/90 backdrop-blur">
        <div className="mx-auto flex w-full max-w-6xl items-center justify-between gap-4 px-4 py-2.5 sm:px-6">
          <Link
            href="/app"
            className="flex items-center gap-2.5 rounded-lg focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
            aria-label="RepSense AI dashboard"
          >
            <span aria-hidden className="grid h-7 w-7 place-items-center rounded-lg bg-lime text-sm font-black text-background">
              R
            </span>
            <span className="text-base font-extrabold italic">
              RepSense <span className="text-lime">AI</span>
            </span>
          </Link>

          <Suspense
            fallback={
              <span className="rounded-lg border border-white/15 px-3 py-1.5 text-sm font-bold text-muted/60">Account</span>
            }
          >
            <AccountMenu />
          </Suspense>
        </div>
      </header>

      <div className="mx-auto flex w-full max-w-6xl flex-1 flex-col gap-2 px-4 py-4 sm:px-6 md:flex-row md:gap-8 md:py-6">
        <AppNav />
        <main id="main" className="min-w-0 flex-1">
          {children}
        </main>
      </div>
    </div>
  );
}
