"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useState } from "react";

const NAV_LINKS = [
  { href: "/features", label: "Features" },
  { href: "/pricing", label: "Pricing" },
  { href: "/support", label: "Support" },
] as const;

const linkBase =
  "rounded-lg px-3 py-2 text-sm font-bold transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime";

function NavLink({ href, label, onNavigate }: { href: string; label: string; onNavigate?: () => void }) {
  const pathname = usePathname();
  const active = pathname === href;
  return (
    <Link
      href={href}
      onClick={onNavigate}
      aria-current={active ? "page" : undefined}
      className={`${linkBase} ${active ? "text-lime" : "text-muted hover:text-foreground"}`}
    >
      {label}
    </Link>
  );
}

/**
 * Disabled sign-in: there is no web auth in this alpha, so this is rendered
 * as a disabled control with an honest explanation rather than a dead link.
 */
function SignInPlaceholder() {
  return (
    <span
      role="button"
      aria-disabled="true"
      title="Web sign-in is not available in this alpha — use the mobile app."
      className="cursor-not-allowed rounded-lg border border-white/15 px-3 py-2 text-sm font-bold text-muted/60 select-none"
    >
      Sign in
    </span>
  );
}

export function SiteHeader() {
  const [open, setOpen] = useState(false);

  return (
    <header className="sticky top-0 z-40 border-b border-white/10 bg-background/90 backdrop-blur">
      <div className="mx-auto flex w-full max-w-5xl items-center justify-between gap-4 px-6 py-4">
        <Link
          href="/"
          className="flex items-center gap-3 rounded-lg focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
          aria-label="RepSense AI home"
        >
          <span aria-hidden className="grid h-9 w-9 place-items-center rounded-xl bg-lime font-black text-background">
            R
          </span>
          <span className="text-lg font-extrabold italic">
            RepSense <span className="text-lime">AI</span>
          </span>
        </Link>

        <nav aria-label="Primary" className="hidden items-center gap-1 md:flex">
          {NAV_LINKS.map((l) => (
            <NavLink key={l.href} href={l.href} label={l.label} />
          ))}
          <SignInPlaceholder />
        </nav>

        <button
          type="button"
          className="grid h-10 w-10 place-items-center rounded-lg border border-white/15 text-foreground transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime md:hidden"
          aria-expanded={open}
          aria-controls="mobile-nav"
          aria-label={open ? "Close navigation menu" : "Open navigation menu"}
          onClick={() => setOpen((v) => !v)}
        >
          <svg aria-hidden viewBox="0 0 24 24" className="h-5 w-5" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round">
            {open ? (
              <>
                <line x1="5" y1="5" x2="19" y2="19" />
                <line x1="19" y1="5" x2="5" y2="19" />
              </>
            ) : (
              <>
                <line x1="4" y1="7" x2="20" y2="7" />
                <line x1="4" y1="12" x2="20" y2="12" />
                <line x1="4" y1="17" x2="20" y2="17" />
              </>
            )}
          </svg>
        </button>
      </div>

      <nav
        id="mobile-nav"
        aria-label="Primary"
        hidden={!open}
        className="border-t border-white/10 px-6 py-3 md:hidden"
      >
        <ul className="flex flex-col gap-1">
          {NAV_LINKS.map((l) => (
            <li key={l.href}>
              <NavLink href={l.href} label={l.label} onNavigate={() => setOpen(false)} />
            </li>
          ))}
          <li className="pt-1">
            <SignInPlaceholder />
            <p className="mt-2 px-3 text-xs text-muted/70">Web sign-in is not available in this alpha — use the mobile app.</p>
          </li>
        </ul>
      </nav>
    </header>
  );
}
