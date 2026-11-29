import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { ApiError, getAdminStats, isAdminAccessDenied, type AdminStats } from "@/lib/api";
import { AdminAccessRequired, AdminApiDown, AdminLoading } from "./_components/states";

export const metadata: Metadata = {
  title: "Overview",
  description: "Live operational counts: registered users by tier and workouts logged in the last 30 days.",
};

const ADMIN_COOKIE = "rs_admin";

const cardClass = "rounded-2xl border border-white/10 bg-surface/70 p-5";
const statClass = "mt-1 text-3xl font-extrabold tabular-nums";

function StatCard({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <section aria-label={label} className={cardClass}>
      <h2 className="text-xs font-bold uppercase tracking-widest text-muted">{label}</h2>
      {children}
    </section>
  );
}

function StatsView({ stats }: { stats: AdminStats }) {
  const tiers = Object.entries(stats.users_by_tier);
  return (
    <div className="flex flex-col gap-6">
      <p className="w-fit rounded-2xl border border-white/10 bg-surface/70 px-5 py-2.5 text-sm text-muted">
        <span className="font-bold text-lime">Live counts</span> — fetched from the admin API at request time. Nothing here is
        sampled, cached or projected.
      </p>

      <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
        <StatCard label="Registered users">
          <p className={statClass}>{stats.users_total}</p>
        </StatCard>
        <StatCard label="Workouts, last 30 days">
          <p className={statClass}>{stats.workouts_last_30d}</p>
        </StatCard>
        <StatCard label="Users by tier">
          {tiers.length === 0 ? (
            <p className="mt-1 text-sm text-muted">No tier data returned.</p>
          ) : (
            <dl className="mt-2 flex flex-col gap-1">
              {tiers.map(([tier, n]) => (
                <div key={tier} className="flex items-baseline justify-between gap-4">
                  <dt className="text-sm text-muted capitalize">{tier}</dt>
                  <dd className="text-lg font-extrabold tabular-nums">{n}</dd>
                </div>
              ))}
            </dl>
          )}
        </StatCard>
      </div>

      <nav aria-label="Admin sections" className="grid grid-cols-1 gap-4 sm:grid-cols-3">
        {[
          { href: "/admin/users", title: "Users", body: "Browse accounts, inspect roles and entitlement, grant or revoke roles." },
          { href: "/admin/deletions", title: "Deletions", body: "Track deletion requests from tombstone through completion." },
          { href: "/admin/audit", title: "Audit log", body: "Every privileged admin action, newest first." },
        ].map((s) => (
          <Link
            key={s.href}
            href={s.href}
            className={`${cardClass} block transition-colors hover:border-lime/40 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime`}
          >
            <p className="font-bold">
              {s.title} <span className="text-lime">→</span>
            </p>
            <p className="mt-1 text-sm text-muted">{s.body}</p>
          </Link>
        ))}
      </nav>
    </div>
  );
}

async function StatsData() {
  const token = (await cookies()).get(ADMIN_COOKIE)?.value;
  if (!token) return <AdminAccessRequired />;

  let stats: AdminStats;
  try {
    stats = (await getAdminStats(token)).data;
  } catch (e) {
    if (isAdminAccessDenied(e)) {
      return <AdminAccessRequired detail={e instanceof ApiError ? `${e.status} ${e.code}` : undefined} />;
    }
    return <AdminApiDown message={e instanceof ApiError ? e.message : "The admin service could not be reached."} />;
  }
  return <StatsView stats={stats} />;
}

export default function AdminOverview() {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <p className="text-sm uppercase tracking-widest text-muted">Administration</p>
        <h1 className="mt-1 text-3xl font-extrabold sm:text-4xl">
          Overview<span className="text-lime">.</span>
        </h1>
        <p className="mt-2 max-w-2xl text-sm text-muted">
          Operational view of the service. Role changes and support actions are audited; private member data — photos,
          measurements, sets and food logs — has no access path from this console.
        </p>
      </header>

      <Suspense fallback={<AdminLoading label="Loading admin statistics" />}>
        <StatsData />
      </Suspense>
    </div>
  );
}
