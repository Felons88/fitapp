import { Suspense } from "react";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { ApiError, listProgramTemplates, type ProgramTemplate } from "@/lib/api";
import { ApiDown, LoadingCards, SignInRequired } from "../_components/data-states";
import { ProgramCatalog } from "./catalog";

export const metadata: Metadata = {
  title: "Programs",
  description: "Structured multi-week training programs — adopt one as a plan.",
};

const SESSION_COOKIE = "session";

async function ProgramsData() {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <SignInRequired />;

  let templates: ProgramTemplate[];
  try {
    templates = (await listProgramTemplates(token)).data;
  } catch (e) {
    if (e instanceof ApiError && e.status === 401) return <SignInRequired />;
    return <ApiDown message={e instanceof ApiError ? e.message : "The RepSense service could not be reached."} />;
  }

  if (templates.length === 0) {
    return (
      <section className="rounded-2xl border border-white/10 bg-surface/70 p-6">
        <h2 className="text-sm font-bold">No programs published yet</h2>
        <p className="mt-2 text-sm text-muted">
          The program catalog is empty in this deployment. When structured plans are published they&apos;ll appear here with a
          week-by-week outline and an enroll action.
        </p>
      </section>
    );
  }

  return <ProgramCatalog templates={templates} />;
}

export default function ProgramsPage() {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <h1 className="text-2xl font-extrabold sm:text-3xl">
          Programs<span className="text-lime">.</span>
        </h1>
        <p className="mt-1 text-sm text-muted">
          Published multi-week programs. Enrolling creates a real plan you can train from — nothing is scheduled silently.
        </p>
      </header>

      <Suspense fallback={<LoadingCards count={4} label="Loading programs" />}>
        <ProgramsData />
      </Suspense>
    </div>
  );
}
