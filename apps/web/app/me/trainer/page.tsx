import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { ApiError, getMyTrainerLinks, type ClientTrainerView, type TrainerLink } from "@/lib/api";
import { SignInRequired, ApiDown, LoadingCards } from "../../app/_components/data-states";
import { AcceptInviteForm, EndLinkForm } from "./link-forms";

export const metadata: Metadata = {
  title: "My trainer",
  description: "Your trainer links: accept invites, control detail sharing, end the relationship.",
  robots: { index: false, follow: false },
};

const SESSION_COOKIE = "session";

const panelClass = "rounded-2xl border border-white/10 bg-surface/70 p-6";

function trainerLabel(link: TrainerLink) {
  return (
    <>
      <p className="text-xs font-bold uppercase tracking-widest text-muted">Trainer</p>
      <p className="mt-0.5 truncate font-mono text-sm font-bold">{link.trainer_id}</p>
      <p className="mt-1 text-xs text-muted">Link opened {new Date(link.created_at).toLocaleDateString()}</p>
    </>
  );
}

function LinksView({ view }: { view: ClientTrainerView }) {
  const empty = view.incoming.length === 0 && view.active.length === 0 && view.ended.length === 0;
  return (
    <div className="flex flex-col gap-6">
      <section aria-labelledby="share-explainer" className={panelClass}>
        <h2 id="share-explainer" className="text-xl font-bold">
          What a linked trainer can see
        </h2>
        <ul className="mt-2 list-disc space-y-1 pl-5 text-sm text-muted">
          <li>
            <strong className="text-foreground">Activity counts</strong> — workouts in the last 30 days, your last active
            date and your current streak.
          </li>
          <li>
            <strong className="text-foreground">Per-session detail</strong> (titles, times, status) — only when you
            enable detail sharing when accepting the invite.
          </li>
          <li>
            <strong className="text-foreground">Never</strong> progress photos or body measurements — no access path
            exists for trainers, whatever the sharing choice.
          </li>
        </ul>
        <p className="mt-2 text-sm text-muted">You can end a link at any time; ending is immediate and terminal.</p>
      </section>

      {empty ? (
        <section className={panelClass}>
          <p className="text-sm font-bold">No trainer links</p>
          <p className="mt-1 text-sm text-muted">
            When a trainer invites you, their invite appears here and nothing is shared until you accept it.
          </p>
        </section>
      ) : (
        <>
          {view.incoming.length > 0 && (
            <section aria-labelledby="incoming-heading" className={panelClass}>
              <h2 id="incoming-heading" className="text-xl font-bold">
                Pending invites
              </h2>
              <ul className="mt-3 flex flex-col gap-4">
                {view.incoming.map((link) => (
                  <li key={link.id} className="rounded-2xl border border-white/10 bg-background/60 p-5">
                    {trainerLabel(link)}
                    <AcceptInviteForm linkId={link.id} />
                  </li>
                ))}
              </ul>
            </section>
          )}

          {view.active.length > 0 && (
            <section aria-labelledby="active-heading" className={panelClass}>
              <h2 id="active-heading" className="text-xl font-bold">
                Active links
              </h2>
              <ul className="mt-3 flex flex-col gap-4">
                {view.active.map((link) => (
                  <li key={link.id} className="rounded-2xl border border-white/10 bg-background/60 p-5">
                    <div className="flex flex-wrap items-start justify-between gap-3">
                      <div className="min-w-0">{trainerLabel(link)}</div>
                      {link.share_details ? (
                        <span className="rounded-full border border-lime/30 bg-lime/5 px-2.5 py-0.5 text-xs font-bold text-lime/90">
                          Session detail shared
                        </span>
                      ) : (
                        <span className="rounded-full border border-white/15 bg-white/5 px-2.5 py-0.5 text-xs font-bold text-muted">
                          Counts only
                        </span>
                      )}
                    </div>
                    <EndLinkForm linkId={link.id} />
                  </li>
                ))}
              </ul>
            </section>
          )}

          {view.ended.length > 0 && (
            <section aria-labelledby="ended-heading" className={panelClass}>
              <h2 id="ended-heading" className="text-xl font-bold">
                Ended links
              </h2>
              <p className="mt-1 text-sm text-muted">History only — ended links share nothing and can&apos;t be reactivated.</p>
              <ul className="mt-3 divide-y divide-white/5">
                {view.ended.map((link) => (
                  <li key={link.id} className="flex items-baseline justify-between gap-4 py-2.5">
                    <span className="truncate font-mono text-xs text-muted">{link.trainer_id}</span>
                    <span className="shrink-0 rounded-full bg-white/10 px-2.5 py-0.5 text-xs font-bold text-muted">ended</span>
                  </li>
                ))}
              </ul>
            </section>
          )}
        </>
      )}
    </div>
  );
}

async function LinksData() {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <SignInRequired />;

  let view: ClientTrainerView;
  try {
    view = (await getMyTrainerLinks(token)).data;
  } catch (e) {
    if (e instanceof ApiError && e.status === 401) return <SignInRequired />;
    return <ApiDown message={e instanceof ApiError ? e.message : "The trainer service could not be reached."} />;
  }
  return <LinksView view={view} />;
}

export default function MyTrainerPage() {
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
            <span className="rounded-full border border-white/15 px-2 py-0.5 text-xs font-bold uppercase tracking-widest text-muted">
              my trainer
            </span>
          </Link>
        </div>
      </header>

      <main id="main" className="mx-auto w-full max-w-4xl flex-1 px-6 py-8">
        <div className="flex flex-col gap-6">
          <header>
            <h1 className="text-3xl font-extrabold sm:text-4xl">
              My trainer<span className="text-lime">.</span>
            </h1>
            <p className="mt-2 max-w-2xl text-sm text-muted">
              Trainer links are client-controlled delegation: a trainer invites you, you decide whether to accept and
              how much they can see, and you can end the relationship at any time.
            </p>
          </header>

          <Suspense fallback={<LoadingCards label="Loading trainer links" />}>
            <LinksData />
          </Suspense>
        </div>
      </main>
    </div>
  );
}
