import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { ApiError, isTrainerAccessDenied, listTrainerClients, type TrainerLink, type TrainerLinkStatus } from "@/lib/api";
import { TrainerAccessRequired, TrainerApiDown, TrainerEmpty, TrainerLoading } from "./_components/states";

export const metadata: Metadata = {
  title: "Clients",
  description: "Your linked clients: invite status, sharing scope and activity summaries.",
};

const SESSION_COOKIE = "session";

const STATUS_STYLES: Record<TrainerLinkStatus, { label: string; className: string }> = {
  pending: { label: "Pending invite", className: "border-white/15 bg-white/5 text-muted" },
  active: { label: "Active", className: "border-lime/40 bg-lime/10 text-lime" },
  ended: { label: "Ended", className: "border-white/10 bg-white/5 text-muted/60" },
};

function StatusBadge({ status }: { status: TrainerLinkStatus }) {
  const s = STATUS_STYLES[status];
  return <span className={`rounded-full border px-2.5 py-0.5 text-xs font-bold ${s.className}`}>{s.label}</span>;
}

/** Honest sharing-scope badge — the trainer never sees photos or measurements either way. */
function ShareBadge({ shareDetails }: { shareDetails: boolean }) {
  return shareDetails ? (
    <span className="rounded-full border border-lime/30 bg-lime/5 px-2.5 py-0.5 text-xs font-bold text-lime/90">
      Session detail shared
    </span>
  ) : (
    <span className="rounded-full border border-white/15 bg-white/5 px-2.5 py-0.5 text-xs font-bold text-muted">
      Counts only
    </span>
  );
}

function ClientRow({ link }: { link: TrainerLink }) {
  return (
    <li className={`rounded-2xl border border-white/10 bg-surface/70 p-5 ${link.status === "ended" ? "opacity-70" : ""}`}>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0">
          <p className="text-xs font-bold uppercase tracking-widest text-muted">Client</p>
          <p className="mt-0.5 truncate font-mono text-sm font-bold">{link.client_id}</p>
          <p className="mt-1 text-xs text-muted">Linked since {new Date(link.created_at).toLocaleDateString()}</p>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <ShareBadge shareDetails={link.share_details} />
          <StatusBadge status={link.status} />
        </div>
      </div>

      <div className="mt-3 flex flex-wrap items-center justify-between gap-2">
        {link.status === "active" ? (
          <Link
            href={`/trainer/clients/${link.id}`}
            className="text-sm font-bold text-lime underline-offset-4 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
          >
            View activity summary →
          </Link>
        ) : link.status === "pending" ? (
          <p className="text-sm text-muted">Waiting for the client to accept — the link activates when they do.</p>
        ) : (
          <p className="text-sm text-muted">Relationship ended — kept as history only.</p>
        )}
      </div>
    </li>
  );
}

function ClientsView({ links }: { links: TrainerLink[] }) {
  if (links.length === 0) {
    return (
      <TrainerEmpty title="No clients yet">
        <p>
          Invite a client by their user id to open a pending link — they control whether it becomes active.{" "}
          <Link
            href="/trainer/invite"
            className="font-bold text-lime underline-offset-4 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
          >
            Invite a client →
          </Link>
        </p>
      </TrainerEmpty>
    );
  }
  return (
    <div className="flex flex-col gap-4">
      <p className="w-fit rounded-2xl border border-white/10 bg-surface/70 px-5 py-2.5 text-sm text-muted">
        <span className="font-bold text-lime">Live links</span> — fetched from the trainer API at request time. You see
        activity counts by default; per-session detail only where the client enabled it. Photos and measurements are
        never shared.
      </p>
      <ul className="flex flex-col gap-3">
        {links.map((link) => (
          <ClientRow key={link.id} link={link} />
        ))}
      </ul>
    </div>
  );
}

async function ClientsData() {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <TrainerAccessRequired />;

  let links: TrainerLink[];
  try {
    links = (await listTrainerClients(token)).data;
  } catch (e) {
    if (isTrainerAccessDenied(e)) {
      return <TrainerAccessRequired detail={e instanceof ApiError ? `${e.status} ${e.code}` : undefined} />;
    }
    return <TrainerApiDown message={e instanceof ApiError ? e.message : "The trainer service could not be reached."} />;
  }
  return <ClientsView links={links} />;
}

export default function TrainerClientsPage() {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <p className="text-sm uppercase tracking-widest text-muted">Trainer portal</p>
        <h1 className="mt-1 text-3xl font-extrabold sm:text-4xl">
          Clients<span className="text-lime">.</span>
        </h1>
        <p className="mt-2 max-w-2xl text-sm text-muted">
          Clients you&apos;ve invited and their link status. Each client decides what you can see — activity counts
          always, session detail only when they&apos;ve opted in.
        </p>
      </header>

      <Suspense fallback={<TrainerLoading label="Loading client links" />}>
        <ClientsData />
      </Suspense>
    </div>
  );
}
