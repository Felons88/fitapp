import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { ApiError, getAdminUser, isAdminAccessDenied, type AdminUserDetail } from "@/lib/api";
import { AdminAccessRequired, AdminApiDown, AdminLoading } from "../../_components/states";
import { RoleForm } from "./role-form";

export const metadata: Metadata = {
  title: "User detail",
  description: "Account profile, roles, entitlement and deletion status.",
};

const ADMIN_COOKIE = "rs_admin";
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const panelClass = "rounded-2xl border border-white/10 bg-surface/70 p-6";

function Row({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="flex items-baseline justify-between gap-4 py-1.5">
      <dt className="text-sm text-muted">{label}</dt>
      <dd className="text-right text-sm font-bold">{children}</dd>
    </div>
  );
}

function DetailView({ user }: { user: AdminUserDetail }) {
  return (
    <div className="flex flex-col gap-6">
      <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
        <section aria-labelledby="profile-heading" className={panelClass}>
          <h2 id="profile-heading" className="text-xl font-bold">
            Profile
          </h2>
          <dl className="mt-3 divide-y divide-white/5">
            <Row label="Email">{user.email}</Row>
            <Row label="User id">
              <span className="font-mono text-xs">{user.id}</span>
            </Row>
            <Row label="Joined">{new Date(user.created_at).toLocaleString()}</Row>
            <Row label="Display name">{user.profile?.display_name ?? "—"}</Row>
            <Row label="Unit system">{user.profile?.unit_system ?? "—"}</Row>
          </dl>
        </section>

        <section aria-labelledby="entitlement-heading" className={panelClass}>
          <h2 id="entitlement-heading" className="text-xl font-bold">
            Entitlement
          </h2>
          {user.entitlement ? (
            <dl className="mt-3 divide-y divide-white/5">
              <Row label="Tier">
                <span className="rounded-full border border-lime/40 bg-lime/10 px-2.5 py-0.5 text-xs font-bold text-lime">
                  {user.entitlement.tier}
                </span>
              </Row>
              <Row label="Source">{user.entitlement.source}</Row>
              <Row label="Expires">
                {user.entitlement.expires_at ? new Date(user.entitlement.expires_at).toLocaleDateString() : "No expiry"}
              </Row>
            </dl>
          ) : (
            <p className="mt-3 text-sm text-muted">No entitlement row — the account is on the free tier.</p>
          )}

          <h3 className="mt-6 text-xs font-bold uppercase tracking-widest text-muted">Deletion status</h3>
          {user.deletion ? (
            <dl className="mt-2 divide-y divide-white/5">
              <Row label="Status">{user.deletion.status}</Row>
              <Row label="Requested">{new Date(user.deletion.requested_at).toLocaleString()}</Row>
              <Row label="Completed">
                {user.deletion.completed_at ? new Date(user.deletion.completed_at).toLocaleString() : "Pending"}
              </Row>
            </dl>
          ) : (
            <p className="mt-2 text-sm text-muted">No deletion request for this account.</p>
          )}
        </section>
      </div>

      <RoleForm userId={user.id} currentRoles={user.roles} />

      <p className="text-xs text-muted">
        The admin API projects operational fields only — progress photos, body measurements, sets and food data are never
        returned and have no access path from this console.
      </p>
    </div>
  );
}

async function UserData({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!UUID_RE.test(id)) {
    return <AdminApiDown message={`“${id}” is not a valid user id — account ids are UUIDs.`} />;
  }

  const token = (await cookies()).get(ADMIN_COOKIE)?.value;
  if (!token) return <AdminAccessRequired />;

  let user: AdminUserDetail;
  try {
    user = (await getAdminUser(token, id)).data;
  } catch (e) {
    if (isAdminAccessDenied(e)) {
      return <AdminAccessRequired detail={e instanceof ApiError ? `${e.status} ${e.code}` : undefined} />;
    }
    if (e instanceof ApiError && e.status === 404) {
      return (
        <section className="rounded-2xl border border-white/10 bg-surface/70 p-6">
          <h2 className="text-xl font-bold">User not found</h2>
          <p className="mt-2 text-sm text-muted">
            No account exists with id <span className="font-mono text-xs">{id}</span>. It may have been fully deleted.
          </p>
          <Link
            href="/admin/users"
            className="mt-4 inline-block text-sm font-bold text-lime underline-offset-4 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
          >
            ← Back to users
          </Link>
        </section>
      );
    }
    return <AdminApiDown message={e instanceof ApiError ? e.message : "The admin service could not be reached."} />;
  }
  return <DetailView user={user} />;
}

export default function AdminUserPage({ params }: PageProps<"/admin/users/[id]">) {
  return (
    <div className="flex flex-col gap-6">
      <header className="flex flex-col gap-3">
        <nav aria-label="Breadcrumb">
          <Link
            href="/admin/users"
            className="text-sm text-muted underline-offset-4 transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
          >
            ← Users
          </Link>
        </nav>
        <h1 className="text-3xl font-extrabold sm:text-4xl">
          User detail<span className="text-lime">.</span>
        </h1>
      </header>

      <Suspense fallback={<AdminLoading label="Loading user detail" />}>
        <UserData params={params} />
      </Suspense>
    </div>
  );
}
