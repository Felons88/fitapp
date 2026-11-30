"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";

const NAV_ITEMS = [
  { href: "/app", label: "Dashboard", exact: true },
  { href: "/app/workouts", label: "Workouts", exact: false },
  { href: "/app/routines", label: "Routines", exact: false },
  { href: "/app/calendar", label: "Calendar", exact: false },
  { href: "/app/progress", label: "Progress", exact: false },
  { href: "/app/programs", label: "Programs", exact: false },
  { href: "/app/assessments", label: "Assessments", exact: false },
  { href: "/app/insights", label: "Insights", exact: false },
  { href: "/app/reports", label: "Reports", exact: false },
  { href: "/app/nutrition", label: "Nutrition", exact: false },
  { href: "/app/journal", label: "Journal", exact: false },
  { href: "/settings/privacy", label: "Settings", exact: false },
] as const;

/**
 * Left nav for the authenticated shell — horizontal scroll strip on small
 * screens, vertical column on md+. Active state via usePathname.
 */
export function AppNav() {
  const pathname = usePathname();
  return (
    <nav aria-label="App" className="shrink-0 md:w-44">
      <ul className="flex gap-1 overflow-x-auto px-4 pb-2 md:flex-col md:px-0 md:pb-0">
        {NAV_ITEMS.map((item) => {
          const active = item.exact ? pathname === item.href : pathname.startsWith(item.href);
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
