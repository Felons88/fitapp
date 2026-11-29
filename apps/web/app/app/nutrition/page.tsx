import { Suspense } from "react";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { ApiError } from "@/lib/api";
import {
  getHydrationDay,
  getNutritionDay,
  localDateYmd,
  WATER_GUIDE_ML,
  type HydrationDay,
  type NutritionDay,
} from "@/lib/data";
import { ApiDown, CardError, LoadingCards, SignInRequired } from "../_components/data-states";
import { NutritionActions } from "./nutrition-actions";

export const metadata: Metadata = {
  title: "Nutrition",
  description: "Today's food and water log.",
};

const SESSION_COOKIE = "session";

const settled = <T,>(p: Promise<T>) => p.then((v) => ({ ok: true as const, v })).catch((e: unknown) => ({ ok: false as const, e }));

const cardClass = "rounded-2xl border border-white/10 bg-surface/70 p-5";

function Bar({ label, value, target, unit, hint }: { label: string; value: number; target: number | null; unit: string; hint?: string }) {
  const pct = target && target > 0 ? Math.min(100, Math.round((value / target) * 100)) : null;
  return (
    <div>
      <div className="flex items-baseline justify-between gap-2 text-sm">
        <p className="font-bold">{label}</p>
        <p className="tabular-nums text-muted">
          {Math.round(value)} {unit}
          {target !== null ? ` / ${target} ${unit}` : ""}
          {hint ? <span className="text-muted/70"> {hint}</span> : null}
        </p>
      </div>
      {pct !== null ? (
        <div
          role="progressbar"
          aria-label={`${label}: ${Math.round(value)} of ${target} ${unit}`}
          aria-valuenow={pct}
          aria-valuemin={0}
          aria-valuemax={100}
          className="mt-1.5 h-2 overflow-hidden rounded-full bg-white/10"
        >
          <div className={`h-full rounded-full ${pct >= 100 ? "bg-lime" : "bg-lime/70"}`} style={{ width: `${pct}%` }} />
        </div>
      ) : (
        <p className="mt-1.5 text-xs text-muted/70">No target set — the bar appears once targets are computed.</p>
      )}
    </div>
  );
}

async function NutritionData() {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <SignInRequired />;

  const today = localDateYmd();
  const [nutrition, hydration] = await Promise.all([
    settled(getNutritionDay(token, today).then((r) => r.data)),
    settled(getHydrationDay(token, today).then((r) => r.data)),
  ]);

  if (!nutrition.ok && !hydration.ok) {
    const first = nutrition.e;
    if (first instanceof ApiError && first.status === 401) return <SignInRequired />;
    return <ApiDown message={first instanceof ApiError ? first.message : "The RepSense service could not be reached."} />;
  }

  const n: NutritionDay | null = nutrition.ok ? nutrition.v : null;
  const h: HydrationDay | null = hydration.ok ? hydration.v : null;

  return (
    <div className="flex flex-col gap-4">
      <section aria-labelledby="totals-heading" className={cardClass}>
        <h2 id="totals-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          Today vs targets
        </h2>
        <div className="mt-4 flex flex-col gap-4">
          {n ? (
            <>
              <Bar label="Calories" value={n.totals.kcal} target={n.target?.kcal ?? null} unit="kcal" />
              <Bar label="Protein" value={n.totals.protein_g} target={n.target?.protein_g ?? null} unit="g" />
            </>
          ) : (
            <CardError />
          )}
          {h ? (
            <Bar label="Water" value={h.total_ml} target={WATER_GUIDE_ML} unit="ml" hint="(guide — not a personalised target)" />
          ) : (
            <CardError />
          )}
        </div>
      </section>

      <section aria-labelledby="entries-heading" className={cardClass}>
        <h2 id="entries-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          Food entries
        </h2>
        {n === null ? (
          <CardError />
        ) : n.entries.length === 0 ? (
          <p className="mt-3 text-sm text-muted">Nothing logged today — add your first meal below.</p>
        ) : (
          <>
            {n.estimate && <p className="mt-2 text-xs text-muted/70">All of today&apos;s entries are estimates.</p>}
            <ul className="mt-3 divide-y divide-white/5">
              {n.entries.map((e) => (
                <li key={e.id} className="flex items-baseline justify-between gap-4 py-2.5">
                  <div className="min-w-0">
                    <p className="truncate text-sm font-bold">{e.description}</p>
                    {e.is_estimate && <p className="text-xs text-muted/70">estimated</p>}
                  </div>
                  <p className="shrink-0 text-sm tabular-nums text-muted">
                    {e.kcal === null ? "—" : `${e.kcal} kcal`}
                    {e.protein_g === null ? "" : ` · ${e.protein_g} g protein`}
                  </p>
                </li>
              ))}
            </ul>
          </>
        )}
      </section>

      <NutritionActions />
    </div>
  );
}

export default function NutritionPage() {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <h1 className="text-2xl font-extrabold sm:text-3xl">
          Nutrition<span className="text-lime">.</span>
        </h1>
        <p className="mt-1 text-sm text-muted">Today&apos;s intake against your computed targets.</p>
      </header>

      <Suspense fallback={<LoadingCards count={3} label="Loading nutrition" />}>
        <NutritionData />
      </Suspense>
    </div>
  );
}
