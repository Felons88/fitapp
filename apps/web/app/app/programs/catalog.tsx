"use client";

import { useState, useTransition } from "react";
import type { ProgramDetail, ProgramEnrollment, ProgramTemplate } from "@/lib/api";
import { enrollInProgram, getProgramDetail, transitionEnrollment, type ActionError } from "./actions";

const ghostBtn =
  "rounded-lg border border-white/15 px-3 py-1.5 text-xs font-bold text-muted transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50";
const dangerBtn =
  "rounded-lg border border-red-400/40 px-3 py-1.5 text-xs font-bold text-red-300 transition-colors hover:bg-red-400/10 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-red-300 disabled:cursor-not-allowed disabled:opacity-50";
const primaryBtn =
  "rounded-lg bg-lime px-3 py-1.5 text-xs font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50";

type DetailState = { status: "loading" } | { status: "error"; message: string } | { status: "ready"; detail: ProgramDetail };

const AREA_LABEL: Record<ProgramTemplate["career_area"], string> = {
  military: "Military",
  firefighting: "Firefighting",
  law_enforcement: "Law enforcement",
  general_tactical: "General tactical",
};

function ProgramDays({ detail }: { detail: ProgramDetail }) {
  if (detail.days.length === 0) {
    return <p className="mt-3 text-sm text-muted">This template has no published sessions yet.</p>;
  }
  const byWeek = new Map<number, ProgramDetail["days"]>();
  for (const d of detail.days) {
    const list = byWeek.get(d.week) ?? [];
    list.push(d);
    byWeek.set(d.week, list);
  }
  const weeks = [...byWeek.entries()].sort(([a], [b]) => a - b);
  return (
    <div className="mt-3 flex flex-col gap-3">
      {weeks.map(([week, days]) => (
        <div key={week}>
          <p className="text-xs font-bold uppercase tracking-widest text-muted">Week {week}</p>
          <ul className="mt-1 flex flex-col gap-2">
            {days.map((d) => (
              <li key={d.id} className="rounded-lg border border-white/5 bg-background/40 px-3 py-2">
                <p className="text-sm font-bold">{d.title}</p>
                <ul className="mt-1 text-xs text-muted">
                  {d.exercises.map((ex, i) => (
                    <li key={i}>
                      {ex.name} — {ex.sets}×{ex.reps}
                      {ex.equipment ? ` · ${ex.equipment}` : ""}
                    </li>
                  ))}
                </ul>
              </li>
            ))}
          </ul>
        </div>
      ))}
    </div>
  );
}

/**
 * The published program catalog. Each card can expand its week/day outline
 * (fetched once on demand) and offers an Enroll button. After a successful
 * enroll the returned enrollment renders as an "active enrollment" card with
 * two-step Complete / Drop confirmations — the API has no enrollment list
 * endpoint, so only enrollments created or confirmed during this visit can be
 * shown.
 */
export function ProgramCatalog({ templates }: { templates: ProgramTemplate[] }) {
  const [open, setOpen] = useState<Set<string>>(new Set());
  const [details, setDetails] = useState<Record<string, DetailState>>({});
  const [enrollErr, setEnrollErr] = useState<Record<string, ActionError | undefined>>({});
  const [enrollment, setEnrollment] = useState<ProgramEnrollment | null>(null);
  const [enrolledTitle, setEnrolledTitle] = useState<string | null>(null);
  const [confirming, setConfirming] = useState<"completed" | "dropped" | null>(null);
  const [cardErr, setCardErr] = useState<ActionError | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();

  const toggle = (t: ProgramTemplate) => {
    setOpen((prev) => {
      const next = new Set(prev);
      if (next.has(t.id)) next.delete(t.id);
      else next.add(t.id);
      return next;
    });
    if (!details[t.id]) {
      setDetails((prev) => ({ ...prev, [t.id]: { status: "loading" } }));
      void getProgramDetail(t.id).then((res) => {
        setDetails((prev) => ({
          ...prev,
          [t.id]: res.ok ? { status: "ready", detail: res.value } : { status: "error", message: res.error.message },
        }));
      });
    }
  };

  const enroll = (t: ProgramTemplate) => {
    setEnrollErr((prev) => ({ ...prev, [t.id]: undefined }));
    setNotice(null);
    startTransition(async () => {
      const res = await enrollInProgram(t.id);
      if (res.ok) {
        setEnrollment(res.value);
        setEnrolledTitle(t.title);
        setConfirming(null);
        setCardErr(null);
        setNotice(`Enrolled in “${t.title}” — it now appears as a plan on the Workouts page.`);
      } else {
        setEnrollErr((prev) => ({ ...prev, [t.id]: res.error }));
      }
    });
  };

  const endEnrollment = (to: "completed" | "dropped") => {
    if (!enrollment) return;
    setCardErr(null);
    startTransition(async () => {
      const res = await transitionEnrollment({ id: enrollment.id, version: enrollment.version, to });
      if (res.ok) {
        setEnrollment(res.value);
        setConfirming(null);
        setNotice(to === "completed" ? "Program marked complete — nice work." : "Enrollment dropped.");
      } else {
        setCardErr(res.error);
      }
    });
  };

  return (
    <div className="flex flex-col gap-4">
      {enrollment && (
        <section aria-labelledby="active-enrollment" className="rounded-2xl border border-lime/30 bg-lime/5 p-5">
          <div className="flex flex-wrap items-baseline justify-between gap-2">
            <h2 id="active-enrollment" className="text-xs font-bold uppercase tracking-widest text-muted">
              Your enrollment
            </h2>
            <span className={`rounded-full px-2.5 py-0.5 text-xs font-bold ${enrollment.status === "active" ? "bg-lime/15 text-lime" : "bg-white/10 text-muted"}`}>
              {enrollment.status}
            </span>
          </div>
          <p className="mt-2 text-sm font-bold">{enrolledTitle ?? enrollment.template_id.slice(0, 8)}</p>
          <p className="mt-1 text-xs text-muted">
            Started {enrollment.started_on}
            {enrollment.plan_id ? " · backed by a plan on the Workouts page" : ""}. Week and day progress aren&apos;t exposed by the
            API yet — your plan days carry the program&apos;s sessions.
          </p>
          {enrollment.status === "active" && (
            <div className="mt-3 flex flex-wrap items-center gap-2">
              {confirming === "completed" ? (
                <>
                  <span className="text-xs text-muted">Mark the whole program complete?</span>
                  <button type="button" onClick={() => endEnrollment("completed")} disabled={pending} className={primaryBtn}>
                    {pending ? "Saving…" : "Confirm complete"}
                  </button>
                  <button type="button" onClick={() => setConfirming(null)} disabled={pending} className={ghostBtn}>
                    Keep going
                  </button>
                </>
              ) : confirming === "dropped" ? (
                <>
                  <span className="text-xs text-red-300">Drop this program? This is final.</span>
                  <button type="button" onClick={() => endEnrollment("dropped")} disabled={pending} className={dangerBtn}>
                    {pending ? "Dropping…" : "Confirm drop"}
                  </button>
                  <button type="button" onClick={() => setConfirming(null)} disabled={pending} className={ghostBtn}>
                    Keep it
                  </button>
                </>
              ) : (
                <>
                  <button type="button" onClick={() => setConfirming("completed")} disabled={pending} className={primaryBtn}>
                    Complete
                  </button>
                  <button type="button" onClick={() => setConfirming("dropped")} disabled={pending} className={dangerBtn}>
                    Drop
                  </button>
                </>
              )}
            </div>
          )}
          {cardErr && (
            <p role="alert" className="mt-3 rounded-lg border border-red-400/30 bg-red-400/10 px-3 py-1.5 text-xs text-red-200">
              {cardErr.message}
              {cardErr.conflict ? " — reload the page to get the latest state, then try again." : ""}
            </p>
          )}
        </section>
      )}

      {notice && (
        <p aria-live="polite" className="rounded-xl border border-lime/30 bg-lime/10 px-4 py-2 text-sm text-lime">
          {notice}
        </p>
      )}

      <ul className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        {templates.map((t) => {
          const expanded = open.has(t.id);
          const d = details[t.id];
          const err = enrollErr[t.id];
          const isEnrolled = enrollment?.template_id === t.id && enrollment.status === "active";
          return (
            <li key={t.id} className="rounded-2xl border border-white/10 bg-surface/70 p-5">
              <div className="flex flex-wrap items-baseline gap-2">
                <p className="text-base font-extrabold">{t.title}</p>
                <span className="rounded-full bg-white/10 px-2.5 py-0.5 text-xs font-bold text-muted">
                  {AREA_LABEL[t.career_area] ?? t.career_area}
                </span>
                <span className="rounded-full bg-white/10 px-2.5 py-0.5 text-xs font-bold text-muted">{t.level}</span>
              </div>
              <p className="mt-1 text-xs font-bold text-muted">
                {t.weeks} week{t.weeks === 1 ? "" : "s"}
              </p>
              <p className="mt-2 text-sm text-muted">{t.description}</p>
              <p className="mt-2 text-xs text-muted/70">
                {t.source_label
                  ? `Based on ${t.source_label}${t.source_version ? ` (${t.source_version})` : ""}.`
                  : "General conditioning — not based on an official test standard."}
              </p>
              <div className="mt-3 flex flex-wrap items-center gap-2">
                <button
                  type="button"
                  aria-expanded={expanded}
                  aria-controls={`program-days-${t.id}`}
                  onClick={() => toggle(t)}
                  className={ghostBtn}
                >
                  {expanded ? "Hide outline" : "View outline"}
                </button>
                {isEnrolled ? (
                  <span className="rounded-full bg-lime/15 px-3 py-1.5 text-xs font-bold text-lime">Enrolled</span>
                ) : (
                  <button type="button" onClick={() => enroll(t)} disabled={pending} className={primaryBtn}>
                    {pending ? "Enrolling…" : "Enroll"}
                  </button>
                )}
              </div>
              {err && (
                <p role="alert" className="mt-3 rounded-lg border border-red-400/30 bg-red-400/10 px-3 py-1.5 text-xs text-red-200">
                  {err.message}
                  {err.conflict ? " — reload the page to get the latest state, then try again." : ""}
                </p>
              )}
              {expanded && (
                <div id={`program-days-${t.id}`}>
                  {!d || d.status === "loading" ? (
                    <p className="mt-3 text-sm text-muted">Loading outline…</p>
                  ) : d.status === "error" ? (
                    <p role="alert" className="mt-3 text-sm text-red-300">
                      {d.message}
                    </p>
                  ) : (
                    <ProgramDays detail={d.detail} />
                  )}
                </div>
              )}
            </li>
          );
        })}
      </ul>
    </div>
  );
}
