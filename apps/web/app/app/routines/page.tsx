import { Suspense } from "react";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { ApiError, listExercises, listRoutines, type Routine } from "@/lib/api";
import { ApiDown, LoadingCards, SignInRequired } from "../_components/data-states";
import { RoutineBuilderForm } from "./routine-builder";
import { RoutineCard } from "./routine-card";

export const metadata: Metadata = {
  title: "Routines",
  description: "Your custom workout routines.",
};

const SESSION_COOKIE = "session";

async function RoutinesData() {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <SignInRequired />;

  const settled = <T,>(p: Promise<T>) => p.then((v) => ({ ok: true as const, v })).catch((e: unknown) => ({ ok: false as const, e }));
  const [routinesRes, exercisesRes] = await Promise.all([
    settled(listRoutines(token).then((r) => r.data)),
    settled(listExercises(token).then((r) => r.data)),
  ]);

  if (!routinesRes.ok) {
    if (routinesRes.e instanceof ApiError && routinesRes.e.status === 401) return <SignInRequired />;
    return <ApiDown message={routinesRes.e instanceof ApiError ? routinesRes.e.message : "The RepSense service could not be reached."} />;
  }

  const routines: Routine[] = routinesRes.v;
  // A failed catalog read degrades the picker to an honest notice — exercise
  // names in existing routines fall back to truncated ids, never guessed.
  const exercises = exercisesRes.ok ? exercisesRes.v : [];

  return (
    <div className="flex flex-col gap-4">
      <p className="rounded-2xl border border-white/10 bg-surface/70 px-5 py-3 text-sm text-muted">
        Routines are reusable exercise templates: an ordered list with sets, a rep range and rest per exercise.{" "}
        <span className="font-bold text-foreground">Archived routines are hidden</span> from this list.
      </p>

      <section aria-labelledby="new-routine-heading" className="rounded-2xl border border-white/10 bg-surface/70 p-5">
        <h2 id="new-routine-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          New routine
        </h2>
        {exercisesRes.ok ? (
          <div className="mt-4">
            <RoutineBuilderForm mode="create" exercises={exercises} />
          </div>
        ) : (
          <p className="mt-3 text-sm text-muted">
            The exercise catalog couldn&apos;t be loaded, so the builder can&apos;t pick exercises. Reload the page to try
            again — nothing was lost.
          </p>
        )}
      </section>

      <section aria-labelledby="routines-heading" className="flex flex-col gap-4">
        <h2 id="routines-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          Your routines
        </h2>
        {routines.length === 0 ? (
          <p className="rounded-2xl border border-white/10 bg-surface/70 p-5 text-sm text-muted">
            No routines yet — build your first one above.
          </p>
        ) : (
          routines.map((routine) => (
            <RoutineCard key={`${routine.id}-v${routine.version}`} routine={routine} exercises={exercises} />
          ))
        )}
      </section>
    </div>
  );
}

export default function RoutinesPage() {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <h1 className="text-2xl font-extrabold sm:text-3xl">
          Routines<span className="text-lime">.</span>
        </h1>
        <p className="mt-1 text-sm text-muted">
          Build custom workout routines from the exercise catalog — edit, copy, archive or delete them here.
        </p>
      </header>

      <Suspense fallback={<LoadingCards count={3} label="Loading routines" />}>
        <RoutinesData />
      </Suspense>
    </div>
  );
}
