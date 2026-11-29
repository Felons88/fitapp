"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";

const NAV_ITEMS = [
  { href: "/trainer", label: "Clients" },
  { href: "/trainer/invite", label: "Invite client" },
] as const;

/**
 * Trainer portal sub-nav shown in the shared header. Horizontal scroll strip;
 * active state via usePathname, matching the admin nav styling.
 */
export function TrainerNav() {
  const pathname = usePathname();
  return (
    <nav aria-label="Trainer portal">
      <ul className="flex gap-1 overflow-x-auto">
        {NAV_ITEMS.map((item) => {
          const active =
            item.href === "/trainer" ? pathname === "/trainer" || pathname.startsWith("/trainer/clients") : pathname.startsWith(item.href);
          return (
            <li key={item.href}>
              <Link
                href={item.href}
                aria-current={active ? "page" : undefined}
                className={`block whitespace-nowrap rounded-lg px-3 py-2 text-sm font-bold transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime ${
                  active ? "bg-surface text-lime" : "text-muted hover:bg-surface/50 hover:text-foreground"
                }`}
              >
                {item.label}
              </Link>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}
