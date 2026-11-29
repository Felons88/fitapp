import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import {
  ADMIN_USERS_PAGE_SIZE,
  ApiError,
  isAdminAccessDenied,
  listAdminUsers,
  parseAdminPage,
  type AdminUserList,
} from "@/lib/api";
import { AdminAccessRequired, AdminApiDown, AdminEmpty, AdminLoading, PageControls } from "../_components/states";

export const metadata: Metadata = {
  title: "Users",
  description: "Browse registered accounts — identity, tier and join date only.",
};

const ADMIN_COOKIE = "rs_admin";

function UsersTable({ data }: { data: AdminUserList }) {
  const totalPages = Math.max(1, Math.ceil(data.total / data.page_size));

  if (data.users.length === 0) {
    return (
      <AdminEmpty title={data.total === 0 ? "No user accounts yet." : `Nothing on page ${data.page}.`}>
        {data.total === 0 ? (
          <p>The admin API returned zero registered accounts.</p>
        ) : (
          <p>
            {data.total} account{data.total === 1 ? "" : "s"} across {totalPages} page{totalPages === 1 ? "" : "s"} —{" "}
            <Link href="/admin/users?page=1" className="font-bold text-lime underline-offset-4 hover:underline">
              back to page 1
            </Link>
            .
          </p>
        )}
      </AdminEmpty>
    );
  }

  return (
    <div className="flex flex-col gap-4">
      <p className="text-sm text-muted">
        <span className="font-bold text-foreground">{data.total}</span> account{data.total === 1 ? "" : "s"} total · page{" "}
        {data.page} of {totalPages} · {data.page_size} per page · ordered by join date, oldest first.
      </p>
      <div className="overflow-x-auto rounded-2xl border border-white/10 bg-surface/70">
        <table className="w-full min-w-[36rem] text-left text-sm">
          <caption className="sr-only">Registered user accounts</caption>
          <thead>
            <tr className="border-b border-white/10 text-xs uppercase tracking-widest text-muted">
              <th scope="col" className="px-5 py-3 font-bold">Email</th>
              <th scope="col" className="px-5 py-3 font-bold">Tier</th>
              <th scope="col" className="px-5 py-3 font-bold">Joined</th>
              <th scope="col" className="px-5 py-3 font-bold">
                <span className="sr-only">Actions</span>
              </th>
            </tr>
          </thead>
          <tbody className="divide-y divide-white/5">
            {data.users.map((u) => (
              <tr key={u.id}>
                <td className="px-5 py-3">
                  <Link
                    href={`/admin/users/${u.id}`}
                    className="font-bold underline-offset-4 hover:text-lime hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
                  >
                    {u.email}
                  </Link>
                </td>
                <td className="px-5 py-3">
                  <span className="rounded-full border border-lime/40 bg-lime/10 px-2.5 py-0.5 text-xs font-bold text-lime">
                    {u.tier}
                  </span>
                </td>
                <td className="px-5 py-3 text-muted">{new Date(u.created_at).toLocaleDateString()}</td>
                <td className="px-5 py-3 text-right">
                  <Link
                    href={`/admin/users/${u.id}`}
                    aria-label={`View details for ${u.email}`}
                    className="text-xs font-bold text-lime underline-offset-4 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
                  >
                    Details →
                  </Link>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      <PageControls
        page={data.page}
        hasPrev={data.page > 1}
        hasNext={data.page < totalPages}
        hrefFor={(p) => `/admin/users?page=${p}`}
        label="User pages"
      />
    </div>
  );
}

async function UsersData({ searchParams }: { searchParams: Promise<{ page?: string | string[] }> }) {
  const token = (await cookies()).get(ADMIN_COOKIE)?.value;
  if (!token) return <AdminAccessRequired />;

  const page = parseAdminPage((await searchParams).page);

  let data: AdminUserList;
  try {
    data = (await listAdminUsers(token, page)).data;
  } catch (e) {
    if (isAdminAccessDenied(e)) {
      return <AdminAccessRequired detail={e instanceof ApiError ? `${e.status} ${e.code}` : undefined} />;
    }
    return <AdminApiDown message={e instanceof ApiError ? e.message : "The admin service could not be reached."} />;
  }
  return <UsersTable data={data} />;
}

export default function AdminUsersPage({ searchParams }: PageProps<"/admin/users">) {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <p className="text-sm uppercase tracking-widest text-muted">Administration</p>
        <h1 className="mt-1 text-3xl font-extrabold sm:text-4xl">
          Users<span className="text-lime">.</span>
        </h1>
        <p className="mt-2 max-w-2xl text-sm text-muted">
          Every registered account, {ADMIN_USERS_PAGE_SIZE} per page. Select an account to view its roles, entitlement and
          deletion status.
        </p>
      </header>

      <Suspense fallback={<AdminLoading label="Loading users" />}>
        <UsersData searchParams={searchParams} />
      </Suspense>
    </div>
  );
}
