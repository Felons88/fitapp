import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import {
  ADMIN_AUDIT_MAX_LIMIT,
  ADMIN_AUDIT_PAGE_SIZE,
  ApiError,
  auditWindowForPage,
  isAdminAccessDenied,
  listAdminAuditLog,
  parseAdminPage,
  type AdminAuditEntry,
} from "@/lib/api";
import { AdminAccessRequired, AdminApiDown, AdminEmpty, AdminLoading, PageControls } from "../_components/states";

export const metadata: Metadata = {
  title: "Audit log",
  description: "Privileged admin actions, newest first.",
};

const ADMIN_COOKIE = "rs_admin";

function AuditTable({ entries, page, fetched }: { entries: AdminAuditEntry[]; page: number; fetched: number }) {
  const maxPage = Math.ceil(ADMIN_AUDIT_MAX_LIMIT / ADMIN_AUDIT_PAGE_SIZE);
  // The API only takes `limit` and returns the newest rows, so page N fetches
  // the first N*page_size rows and renders the slice for its window.
  const slice = entries.slice((page - 1) * ADMIN_AUDIT_PAGE_SIZE, page * ADMIN_AUDIT_PAGE_SIZE);
  const hasNext = page < maxPage && fetched === page * ADMIN_AUDIT_PAGE_SIZE;

  if (slice.length === 0) {
    return (
      <AdminEmpty title={page === 1 ? "No audit entries yet." : `Nothing on page ${page}.`}>
        <p>
          {page === 1 ? (
            "The audit log is empty — no privileged admin action has been recorded."
          ) : (
            <>
              Only {fetched} {fetched === 1 ? "entry" : "entries"} exist —{" "}
              <Link href="/admin/audit?page=1" className="font-bold text-lime underline-offset-4 hover:underline">
                back to page 1
              </Link>
              .
            </>
          )}
        </p>
      </AdminEmpty>
    );
  }

  return (
    <div className="flex flex-col gap-4">
      <p className="text-sm text-muted">
        Page {page} · {ADMIN_AUDIT_PAGE_SIZE} entries per page · newest first. The API returns at most the{" "}
        {ADMIN_AUDIT_MAX_LIMIT} most recent entries.
      </p>
      <div className="overflow-x-auto rounded-2xl border border-white/10 bg-surface/70">
        <table className="w-full min-w-[44rem] text-left text-sm">
          <caption className="sr-only">Admin audit log</caption>
          <thead>
            <tr className="border-b border-white/10 text-xs uppercase tracking-widest text-muted">
              <th scope="col" className="px-5 py-3 font-bold">Time</th>
              <th scope="col" className="px-5 py-3 font-bold">Actor</th>
              <th scope="col" className="px-5 py-3 font-bold">Action</th>
              <th scope="col" className="px-5 py-3 font-bold">Target</th>
              <th scope="col" className="px-5 py-3 font-bold">Detail</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-white/5">
            {slice.map((a) => (
              <tr key={a.id}>
                <td className="px-5 py-3 whitespace-nowrap text-muted">{new Date(a.created_at).toLocaleString()}</td>
                <td className="px-5 py-3 font-mono text-xs text-muted">{a.actor_id ?? "system"}</td>
                <td className="px-5 py-3 font-bold">{a.action}</td>
                <td className="px-5 py-3 font-mono text-xs text-muted">{a.target ?? "—"}</td>
                <td className="px-5 py-3 font-mono text-xs text-muted">
                  {Object.keys(a.detail).length === 0 ? "—" : JSON.stringify(a.detail)}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      <PageControls
        page={page}
        hasPrev={page > 1}
        hasNext={hasNext}
        hrefFor={(p) => `/admin/audit?page=${p}`}
        label="Audit log pages"
      />
    </div>
  );
}

async function AuditData({ searchParams }: { searchParams: Promise<{ page?: string | string[] }> }) {
  const token = (await cookies()).get(ADMIN_COOKIE)?.value;
  if (!token) return <AdminAccessRequired />;

  const page = parseAdminPage((await searchParams).page);
  const { limit } = auditWindowForPage(page);

  let entries: AdminAuditEntry[];
  try {
    entries = (await listAdminAuditLog(token, limit)).data;
  } catch (e) {
    if (isAdminAccessDenied(e)) {
      return <AdminAccessRequired detail={e instanceof ApiError ? `${e.status} ${e.code}` : undefined} />;
    }
    return <AdminApiDown message={e instanceof ApiError ? e.message : "The admin service could not be reached."} />;
  }
  return <AuditTable entries={entries} page={page} fetched={entries.length} />;
}

export default function AdminAuditPage({ searchParams }: PageProps<"/admin/audit">) {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <p className="text-sm uppercase tracking-widest text-muted">Administration</p>
        <h1 className="mt-1 text-3xl font-extrabold sm:text-4xl">
          Audit log<span className="text-lime">.</span>
        </h1>
        <p className="mt-2 max-w-2xl text-sm text-muted">
          Every privileged action recorded by the service — role grants and revokes included — newest first.
        </p>
      </header>

      <Suspense fallback={<AdminLoading label="Loading audit log" />}>
        <AuditData searchParams={searchParams} />
      </Suspense>
    </div>
  );
}
