import Link from "next/link";
import type { Metadata } from "next";
import { SettingsNav } from "./settings-nav";

export const metadata: Metadata = {
  title: { default: "Settings", template: "%s — RepSense AI" },
  description: "RepSense account settings: privacy, notifications and subscription.",
};

/**
 * Shared shell for the settings surface: skip link, a slim top bar with the
 * RepSense mark, and the settings sub-nav (Privacy / Notifications /
 * Subscription). Mirrors the authenticated app shell at app/app/layout.tsx but
 * single-column — each page renders its own <main id="main">.
 */
export default function SettingsLayout({ children }: LayoutProps<"/settings">) {
  return (
    <div className="flex min-h-full flex-1 flex-col">
      <a
        href="#main"
        className="sr-only focus:not-sr-only focus:absolute focus:top-4 focus:left-4 focus:z-50 focus:rounded-xl focus:bg-lime focus:px-4 focus:py-2 focus:font-bold focus:text-background focus:outline-none"
      >
        Skip to content
      </a>

      <header className="sticky top-0 z-40 border-b border-white/10 bg-background/90 backdrop-blur">
        <div className="mx-auto flex w-full max-w-4xl flex-wrap items-center justify-between gap-x-6 gap-y-2 px-6 py-2.5">
          <Link
            href="/app"
            className="flex items-center gap-2.5 rounded-lg focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
            aria-label="Back to the RepSense app"
          >
            <span aria-hidden className="grid h-7 w-7 place-items-center rounded-lg bg-lime text-sm font-black text-background">
              R
            </span>
            <span className="text-base font-extrabold italic">
              RepSense <span className="text-lime">AI</span>
            </span>
          </Link>
          <SettingsNav />
        </div>
      </header>

      {children}
    </div>
  );
}
