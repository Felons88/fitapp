import { Suspense } from "react";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { ApiError, listJournalEntries, type JournalEntry } from "@/lib/api";
import { localDateYmd } from "@/lib/data";
import { ApiDown, LoadingCards, SignInRequired } from "../_components/data-states";
import { JournalCreateForm, JournalEntryControls } from "./journal-client";

export const metadata: Metadata = {
  title: "Journal",
  description: "Your private training journal.",
};

const SESSION_COOKIE = "session";

async function JournalData() {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <SignInRequired />;

  let entries: JournalEntry[];
  try {
    entries = (await listJournalEntries(token)).data.entries;
  } catch (e) {
    if (e instanceof ApiError && e.status === 401) return <SignInRequired />;
    return <ApiDown message={e instanceof ApiError ? e.message : "The RepSense service could not be reached."} />;
  }

  const today = localDateYmd();

  return (
    <div className="flex flex-col gap-4">
      <p className="rounded-2xl border border-white/10 bg-surface/70 px-5 py-3 text-sm text-muted">
        Entries are <span className="font-bold text-foreground">private to you</span> — they are never shared with
        trainers, friends or other members.
      </p>

      <JournalCreateForm today={today} />

      <section aria-labelledby="entries-heading" className="flex flex-col gap-4">
        <h2 id="entries-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          Your entries
        </h2>
        {entries.length === 0 ? (
          <p className="rounded-2xl border border-white/10 bg-surface/70 p-5 text-sm text-muted">
            No entries yet — write your first reflection above.
          </p>
        ) : (
          entries.map((entry) => <JournalEntryControls key={entry.id} entry={entry} />)
        )}
      </section>
    </div>
  );
}

export default function JournalPage() {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <h1 className="text-2xl font-extrabold sm:text-3xl">
          Journal<span className="text-lime">.</span>
        </h1>
        <p className="mt-1 text-sm text-muted">A private log of how training is going — write, edit or remove entries.</p>
      </header>

      <Suspense fallback={<LoadingCards count={3} label="Loading journal" />}>
        <JournalData />
      </Suspense>
    </div>
  );
}
