import { Suspense } from "react";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import {
  ApiError,
  compareAssessments,
  listAssessmentProtocols,
  listAssessments,
  type AssessmentComparison,
  type AssessmentProtocol,
  type AssessmentResult,
} from "@/lib/api";
import { localDateYmd } from "@/lib/data";
import { ApiDown, CardError, LoadingCards, SignInRequired } from "../_components/data-states";
import { LogResultForm } from "./log-form";
import { DeleteResultButton } from "./delete-button";

export const metadata: Metadata = {
  title: "Assessments",
  description: "Benchmark fitness assessments — protocols, results and comparisons.",
};

const SESSION_COOKIE = "session";

const settled = <T,>(p: Promise<T>) => p.then((v) => ({ ok: true as const, v })).catch((e: unknown) => ({ ok: false as const, e }));

const cardClass = "rounded-2xl border border-white/10 bg-surface/70 p-5";

const METRIC_LABEL: Record<string, string> = { reps: "reps", seconds: "s", cm: "cm" };

/** Latest-vs-previous line for one protocol — baseline, compared, or an honest failure. */
function ComparisonLine({ comparison }: { comparison: AssessmentComparison | null }) {
  if (comparison === null) {
    return <p className="mt-1 text-xs text-muted">Couldn&apos;t load the comparison for this protocol.</p>;
  }
  if (comparison.status === "baseline") {
    return (
      <p className="mt-1 text-xs text-muted">
        Baseline set: {comparison.value} — your next result on this protocol will be compared against it.
      </p>
    );
  }
  const arrow = comparison.delta === 0 ? "→" : comparison.improved ? "↑" : "↓";
  const verb = comparison.delta === 0 ? "unchanged" : comparison.improved ? "improved" : "down";
  return (
    <div className="mt-1">
      <p className={`text-xs font-bold ${comparison.improved ? "text-lime" : "text-muted"}`}>
        {arrow} {verb} {Math.abs(comparison.delta)} — {comparison.previous} → {comparison.latest}
      </p>
      {comparison.caveat && <p className="mt-1 text-xs text-muted/80 italic">{comparison.caveat}</p>}
    </div>
  );
}

function ResultTable({ results, protocol }: { results: AssessmentResult[]; protocol: AssessmentProtocol | undefined }) {
  const name = protocol?.name ?? "this protocol";
  return (
    <table className="mt-2 w-full text-sm">
      <thead>
        <tr className="border-b border-white/10 text-left text-xs uppercase tracking-widest text-muted">
          <th scope="col" className="py-1.5 pr-4 font-medium">Date</th>
          <th scope="col" className="py-1.5 pr-4 font-medium">Value</th>
          <th scope="col" className="py-1.5 pr-4 font-medium">Conditions</th>
          <th scope="col" className="py-1.5 font-medium"><span className="sr-only">Delete</span></th>
        </tr>
      </thead>
      <tbody>
        {results.map((r) => (
          <tr key={r.id} className="border-b border-white/5">
            <td className="py-1.5 pr-4 text-muted">{r.local_date}</td>
            <td className="py-1.5 pr-4 font-bold tabular-nums">
              {r.value} {METRIC_LABEL[r.metric] ?? r.metric}
            </td>
            <td className="py-1.5 pr-4 text-xs text-muted">
              {r.conditions?.fatigued ? <span className="mr-1 rounded-full bg-yellow-400/15 px-2 py-0.5 font-bold text-yellow-300">fatigued</span> : null}
              {r.conditions?.notes ?? ""}
            </td>
            <td className="py-1.5 text-right">
              <DeleteResultButton resultId={r.id} label={`${r.local_date} ${name}`} />
            </td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}

async function AssessmentsData() {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <SignInRequired />;

  const [protocolsRes, resultsRes] = await Promise.all([
    settled(listAssessmentProtocols(token).then((r) => r.data)),
    settled(listAssessments(token).then((r) => r.data)),
  ]);

  if (!protocolsRes.ok && !resultsRes.ok) {
    const firstErr = ([protocolsRes, resultsRes].find((r) => !r.ok) as { e: unknown } | undefined)?.e;
    if (firstErr instanceof ApiError && firstErr.status === 401) return <SignInRequired />;
    return <ApiDown message={firstErr instanceof ApiError ? firstErr.message : "The RepSense service could not be reached."} />;
  }

  const protocols: AssessmentProtocol[] = protocolsRes.ok ? protocolsRes.v.protocols : [];
  const results: AssessmentResult[] = resultsRes.ok ? resultsRes.v.results : [];

  // Compare only for protocols that actually have results — the API 404s otherwise.
  const protocolCodes = [...new Set(results.map((r) => r.protocol))];
  const comparisons = new Map<string, AssessmentComparison | null>();
  await Promise.all(
    protocolCodes.map(async (code) => {
      const res = await settled(compareAssessments(token, code).then((r) => r.data));
      comparisons.set(code, res.ok ? res.v : null);
    }),
  );

  const protocolByCode = new Map(protocols.map((p) => [p.code, p]));
  const groups = protocolCodes.map((code) => ({
    code,
    protocol: protocolByCode.get(code),
    results: results.filter((r) => r.protocol === code),
    comparison: comparisons.get(code) ?? null,
  }));

  return (
    <div className="flex flex-col gap-4">
      <section aria-labelledby="protocols-heading" className={cardClass}>
        <h2 id="protocols-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          Approved protocols
        </h2>
        {!protocolsRes.ok ? (
          <div className="mt-3">
            <CardError />
          </div>
        ) : protocols.length === 0 ? (
          <p className="mt-3 text-sm text-muted">No assessment protocols are published in this deployment.</p>
        ) : (
          <ul className="mt-3 grid grid-cols-1 gap-3 md:grid-cols-3">
            {protocols.map((p) => (
              <li key={p.code} className="rounded-xl border border-white/5 bg-background/40 px-4 py-3">
                <p className="text-sm font-bold">{p.name}</p>
                <p className="mt-0.5 text-xs font-bold text-muted">
                  {p.min}–{p.max} {p.metric} · {p.direction === "higher" ? "higher is better" : "lower is better"}
                </p>
                <p className="mt-1.5 text-xs text-muted">{p.instructions}</p>
              </li>
            ))}
          </ul>
        )}
      </section>

      {protocolsRes.ok && protocols.length > 0 ? (
        <LogResultForm protocols={protocols} defaultDate={localDateYmd()} />
      ) : (
        <section className={cardClass}>
          <h2 className="text-xs font-bold uppercase tracking-widest text-muted">Log a result</h2>
          <p className="mt-3 text-sm text-muted">
            The protocol catalog {protocolsRes.ok ? "is empty" : "couldn't load"}, so there&apos;s nothing valid to record
            against right now.
          </p>
        </section>
      )}

      <section aria-labelledby="history-heading" className={cardClass}>
        <h2 id="history-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
          History &amp; same-protocol comparison
        </h2>
        {!resultsRes.ok ? (
          <div className="mt-3">
            <CardError />
          </div>
        ) : groups.length === 0 ? (
          <p className="mt-3 text-sm text-muted">No results logged yet — record your first attempt above to set a baseline.</p>
        ) : (
          <div className="mt-3 flex flex-col gap-5">
            {groups.map((g) => (
              <div key={g.code}>
                <h3 className="text-sm font-bold">{g.protocol?.name ?? g.code}</h3>
                <ComparisonLine comparison={g.comparison} />
                <ResultTable results={g.results} protocol={g.protocol} />
              </div>
            ))}
          </div>
        )}
        {resultsRes.ok && groups.length > 0 && (
          <p className="mt-3 text-xs text-muted">
            Comparisons only ever run within one protocol — benchmarks aren&apos;t cross-comparable.
          </p>
        )}
      </section>
    </div>
  );
}

export default function AssessmentsPage() {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <h1 className="text-2xl font-extrabold sm:text-3xl">
          Assessments<span className="text-lime">.</span>
        </h1>
        <p className="mt-1 text-sm text-muted">
          Approved benchmark protocols with recorded results and like-for-like comparisons over time.
        </p>
      </header>

      <Suspense fallback={<LoadingCards count={3} label="Loading assessments" />}>
        <AssessmentsData />
      </Suspense>
    </div>
  );
}
