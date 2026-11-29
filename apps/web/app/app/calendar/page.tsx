import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import {
  ApiError,
  getCalendarMonth,
  parseCalendarMonth,
  shiftCalendarMonth,
  type CalendarMonth,
  type ScheduledSession,
} from "@/lib/api";
import { localDateYmd } from "@/lib/data";
import { ApiDown, LoadingCards, SignInRequired } from "../_components/data-states";
import { ScheduleForm } from "./schedule-form";
import { ScheduledEntryActions } from "./scheduled-actions";

export const metadata: Metadata = {
  title: "Calendar",
  description: "Your scheduled sessions and logged workouts, month by month.",
};

const SESSION_COOKIE = "session";

type SearchParams = Promise<Record<string, string | string[] | undefined>>;

const cardClass = "rounded-2xl border border-white/10 bg-surface/70 p-5";
const WEEKDAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"] as const;

function first(v: string | string[] | undefined): string | undefined {
  return Array.isArray(v) ? v[0] : v;
}

const STATUS_CHIP: Record<ScheduledSession["status"], string> = {
  planned: "bg-lime/15 text-lime",
  completed: "bg-white/10 text-muted",
  skipped: "bg-white/10 text-muted/70",
  rescheduled: "bg-white/10 text-muted",
};

/** One cell of the month grid: scheduled entries (intent) plus real logged workouts. */
function DayCell({
  date,
  day,
  inMonth,
  isToday,
  scheduled,
  workouts,
}: {
  date: string;
  day: number | null;
  inMonth: boolean;
  isToday: boolean;
  scheduled: ScheduledSession[];
  workouts: { id: string; title: string; status: string }[];
}) {
  if (!inMonth || day === null) {
    return <div aria-hidden className="min-h-20 rounded-lg bg-white/[0.02]" />;
  }
  return (
    <div className={`min-h-20 rounded-lg border p-1.5 ${isToday ? "border-lime/50 bg-lime/5" : "border-white/5 bg-background/40"}`}>
      <p className={`text-xs font-bold ${isToday ? "text-lime" : "text-muted"}`}>
        {day}
        {isToday ? <span className="sr-only"> (today)</span> : null}
      </p>
      <ul className="mt-1 flex flex-col gap-1">
        {scheduled.map((s) => (
          <li key={s.id} className="truncate text-[11px] leading-tight" title={`${s.title} — ${s.status}`}>
            <span className="font-bold">{s.title}</span>
            {s.status !== "planned" && <span className="text-muted/70"> ({s.status})</span>}
          </li>
        ))}
        {workouts.map((w) => (
          <li key={w.id} className="truncate text-[11px] leading-tight text-lime" title={`${w.title} — ${w.status}`}>
            <span className="font-bold">●</span> {w.title}
          </li>
        ))}
      </ul>
      <span className="sr-only">
        {scheduled.length === 0 && workouts.length === 0 ? `${date}: nothing scheduled or logged` : ""}
      </span>
    </div>
  );
}

async function CalendarData({ searchParams }: { searchParams: SearchParams }) {
  const sp = await searchParams;
  const today = localDateYmd();
  const currentMonth = today.slice(0, 7);
  const month = parseCalendarMonth(first(sp.month)) ?? currentMonth;

  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <SignInRequired />;

  let data: CalendarMonth;
  try {
    data = (await getCalendarMonth(token, month)).data;
  } catch (e) {
    if (e instanceof ApiError && e.status === 401) return <SignInRequired />;
    return <ApiDown message={e instanceof ApiError ? e.message : "The RepSense service could not be reached."} />;
  }

  const [y, m] = data.month.split("-").map(Number) as [number, number];
  const daysInMonth = new Date(Date.UTC(y, m, 0)).getUTCDate();
  const firstDow = (new Date(Date.UTC(y, m - 1, 1)).getUTCDay() + 6) % 7; // Monday-first

  const scheduledByDay = new Map<string, ScheduledSession[]>();
  for (const s of data.scheduled) {
    const list = scheduledByDay.get(s.local_date) ?? [];
    list.push(s);
    scheduledByDay.set(s.local_date, list);
  }
  const workoutsByDay = new Map<string, { id: string; title: string; status: string }[]>();
  for (const w of data.workouts) {
    const key = localDateYmd(new Date(w.started_at));
    const list = workoutsByDay.get(key) ?? [];
    list.push(w);
    workoutsByDay.set(key, list);
  }

  const cells: ({ day: number; date: string } | { day: null; date: string })[] = [];
  for (let i = 0; i < firstDow; i++) cells.push({ day: null, date: `pad-${i}` });
  for (let d = 1; d <= daysInMonth; d++) cells.push({ day: d, date: `${data.month}-${String(d).padStart(2, "0")}` });
  while (cells.length % 7 !== 0) cells.push({ day: null, date: `trail-${cells.length}` });

  const monthLabel = new Date(Date.UTC(y, m - 1, 1)).toLocaleDateString("en-GB", { month: "long", year: "numeric", timeZone: "UTC" });
  const planned = data.scheduled.filter((s) => s.status === "planned");
  const closed = data.scheduled.filter((s) => s.status !== "planned");

  const monthHref = (delta: number) => `/app/calendar?month=${shiftCalendarMonth(data.month, delta)}`;

  return (
    <div className="flex flex-col gap-4">
      <section aria-labelledby="month-heading" className={cardClass}>
        <div className="flex items-center justify-between gap-4">
          <h2 id="month-heading" className="text-sm font-extrabold">
            {monthLabel}
          </h2>
          {/* Plain links: month navigation works without JavaScript. */}
          <nav aria-label="Change month" className="flex gap-2">
            <Link
              href={monthHref(-1)}
              className="rounded-lg border border-white/15 px-3 py-1.5 text-xs font-bold text-muted transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
            >
              ← Prev
            </Link>
            {data.month !== currentMonth && (
              <Link
                href="/app/calendar"
                className="rounded-lg border border-white/15 px-3 py-1.5 text-xs font-bold text-muted transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
              >
                Today
              </Link>
            )}
            <Link
              href={monthHref(1)}
              className="rounded-lg border border-white/15 px-3 py-1.5 text-xs font-bold text-muted transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
            >
              Next →
            </Link>
          </nav>
        </div>

        <div className="mt-4 grid grid-cols-7 gap-1.5" role="grid" aria-label={`Sessions for ${monthLabel}`}>
          {WEEKDAYS.map((d) => (
            <div key={d} className="pb-1 text-center text-[10px] font-bold uppercase tracking-widest text-muted" role="columnheader">
              {d}
            </div>
          ))}
          {cells.map((c) =>
            c.day === null ? (
              <DayCell key={c.date} date={c.date} day={null} inMonth={false} isToday={false} scheduled={[]} workouts={[]} />
            ) : (
              <DayCell
                key={c.date}
                date={c.date}
                day={c.day}
                inMonth
                isToday={c.date === today}
                scheduled={scheduledByDay.get(c.date) ?? []}
                workouts={workoutsByDay.get(c.date) ?? []}
              />
            ),
          )}
        </div>
        <p className="mt-3 text-xs text-muted">
          <span className="font-bold text-lime">●</span> marks a logged workout. Plain titles are planned sessions.
        </p>
      </section>

      <ScheduleForm defaultDate={data.month === currentMonth ? today : `${data.month}-01`} />

      <section aria-labelledby="scheduled-list-heading" className={cardClass}>
        <h2 id="scheduled-list-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          Scheduled sessions — {monthLabel}
        </h2>
        {data.scheduled.length === 0 ? (
          <p className="mt-3 text-sm text-muted">Nothing scheduled this month — plan a session above.</p>
        ) : (
          <ul className="mt-3 divide-y divide-white/5">
            {planned.map((s) => (
              <li key={s.id} className="py-3">
                <div className="flex flex-wrap items-baseline gap-2">
                  <p className="text-sm font-bold">{s.title}</p>
                  <p className="text-xs text-muted">{s.local_date}</p>
                  <span className={`rounded-full px-2.5 py-0.5 text-xs font-bold ${STATUS_CHIP[s.status]}`}>{s.status}</span>
                </div>
                <ScheduledEntryActions entry={s} />
              </li>
            ))}
            {closed.map((s) => (
              <li key={s.id} className="py-3">
                <div className="flex flex-wrap items-baseline gap-2">
                  <p className="text-sm font-bold text-muted">{s.title}</p>
                  <p className="text-xs text-muted">{s.local_date}</p>
                  <span className={`rounded-full px-2.5 py-0.5 text-xs font-bold ${STATUS_CHIP[s.status]}`}>{s.status}</span>
                </div>
              </li>
            ))}
          </ul>
        )}
        {closed.length > 0 && (
          <p className="mt-2 text-xs text-muted">
            Only &apos;planned&apos; sessions can be changed — skipped, rescheduled and completed entries are locked by the API.
          </p>
        )}
      </section>
    </div>
  );
}

export default function CalendarPage({ searchParams }: PageProps<"/app/calendar">) {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <h1 className="text-2xl font-extrabold sm:text-3xl">
          Calendar<span className="text-lime">.</span>
        </h1>
        <p className="mt-1 text-sm text-muted">
          Plan sessions and see them alongside what you actually logged — dates stay in your timezone.
        </p>
      </header>

      <Suspense fallback={<LoadingCards count={3} label="Loading calendar" />}>
        <CalendarData searchParams={searchParams} />
      </Suspense>
    </div>
  );
}
