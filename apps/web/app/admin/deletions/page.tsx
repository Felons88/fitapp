import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { ApiError, isAdminAccessDenied, listAdminDeletions, type AdminDeletion } from "@/lib/api";
import { AdminAccessRequired, AdminApiDown, AdminEmpty, AdminLoading } from "../_components/states";

export const metadata: Metadata = {
  title: "Deletions",
  description: "Deletion requests: status, request and completion times.",
};

const ADMIN_COOKIE = "rs_admin";

const STATUS_STYLES: Record<string, string> = {
  completed: "bg-lime/15 text-lime",
  failed: "bg-red-400/15 text-red-300",
};

function statusBadge(status: string) {
  return (
    <span className={`rounded-full px-2.5 py-0.5 text-xs font-bold ${STATUS_STYLES[status] ?? "bg-white/10 text-muted"}`}>
      {status}
    </span>
  );
}

function DeletionsTable({ rows }: { rows: AdminDeletion[] }) {
  if (rows.length === 0) {
    return (
      <AdminEmpty title="No deletion requests.">
        <p>The admin API returned an empty list — no account has requested deletion.</p>
      </AdminEmpty>
    );
  }

  return (
    <div className="flex flex-col gap-4">
      <p className="text-sm text-muted">
        <span className="font-bold text-foreground">{rows.length}</span> request{rows.length === 1 ? "" : "s"}, newest first.
        The API returns at most the 200 most recent.
      </p>
      <div className="overflow-x-auto rounded-2xl border border-white/10 bg-surface/70">
        <table className="w-full min-w-[40rem] text-left text-sm">
          <caption className="sr-only">Account deletion requests</caption>
          <thead>
            <tr className="border-b border-white/10 text-xs uppercase tracking-widest text-muted">
              <th scope="col" className="px-5 py-3 font-bold">Request</th>
              <th scope="col" className="px-5 py-3 font-bold">Account</th>
              <th scope="col" className="px-5 py-3 font-bold">Status</th>
              <th scope="col" className="px-5 py-3 font-bold">Requested</th>
              <th scope="col" className="px-5 py-3 font-bold">Completed</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-white/5">
            {rows.map((d) => (
              <tr key={d.id}>
                <td className="px-5 py-3 font-mono text-xs text-muted">{d.id}</td>
                <td className="px-5 py-3">
                  <Link
                    href={`/admin/users/${d.owner_id}`}
                    className="font-mono text-xs font-bold underline-offset-4 hover:text-lime hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
                    aria-label={`View account ${d.owner_id}`}
                  >
                    {d.owner_id}
                  </Link>
                </td>
                <td className="px-5 py-3">{statusBadge(d.status)}</td>
                <td className="px-5 py-3 text-muted">{new Date(d.requested_at).toLocaleString()}</td>
                <td className="px-5 py-3 text-muted">
                  {d.completed_at ? new Date(d.completed_at).toLocaleString() : "—"}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}

async function DeletionsData() {
  const token = (await cookies()).get(ADMIN_COOKIE)?.value;
  if (!token) return <AdminAccessRequired />;

  let rows: AdminDeletion[];
  try {
    rows = (await listAdminDeletions(token)).data;
  } catch (e) {
    if (isAdminAccessDenied(e)) {
      return <AdminAccessRequired detail={e instanceof ApiError ? `${e.status} ${e.code}` : undefined} />;
    }
    return <AdminApiDown message={e instanceof ApiError ? e.message : "The admin service could not be reached."} />;
  }
  return <DeletionsTable rows={rows} />;
}

export default function AdminDeletionsPage() {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <p className="text-sm uppercase tracking-widest text-muted">Administration</p>
        <h1 className="mt-1 text-3xl font-extrabold sm:text-4xl">
          Deletions<span className="text-lime">.</span>
        </h1>
        <p className="mt-2 max-w-2xl text-sm text-muted">
          Every deletion request from tombstone to completion. Requests are member-initiated — this console is read-only for
          deletions.
        </p>
      </header>

      <Suspense fallback={<AdminLoading label="Loading deletion requests" />}>
        <DeletionsData />
      </Suspense>
    </div>
  );
}
