import { cookies } from "next/headers";
import { ApiError, listExercises } from "@/lib/api";
import { listPlans, planExerciseRows, type Plan } from "@/lib/data";
import { CardError } from "../_components/data-states";
import { PlanSwapControl } from "./plan-swap";

const SESSION_COOKIE = "session";

const cardClass = "rounded-2xl border border-white/10 bg-surface/70 p-5";

/**
 * The caller's training plans with a Swap control on each exercise row (F16).
 * The swap is guarded by If-Match on the plan version rendered here — a stale
 * page gets an honest 409 + reload, not a silent overwrite.
 */
export async function PlansSection() {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return null;

  const settled = <T,>(p: Promise<T>) => p.then((v) => ({ ok: true as const, v })).catch((e: unknown) => ({ ok: false as const, e }));
  const [plansRes, exercisesRes] = await Promise.all([
    settled(listPlans(token).then((r) => r.data)),
    settled(listExercises(token).then((r) => r.data)),
  ]);
  if (!plansRes.ok && plansRes.e instanceof ApiError && plansRes.e.status === 401) return null;
  const plans: Plan[] | null = plansRes.ok ? plansRes.v : null;
  // Names are cosmetic — a failed catalog read degrades to truncated ids, not a card error.
  const names = new Map<string, string>((exercisesRes.ok ? exercisesRes.v : []).map((e) => [e.id, e.name]));

  const exerciseName = (id: string) => names.get(id) ?? id.slice(0, 8);

  return (
    <section aria-labelledby="plans-heading" className={cardClass}>
      <h2 id="plans-heading" className="text-xs font-bold uppercase tracking-widest text-muted">
        Your plans
      </h2>
      {plans === null ? (
        <div className="mt-3">
          <CardError />
        </div>
      ) : plans.length === 0 ? (
        <p className="mt-3 text-sm text-muted">
          No active plans — build one or enroll in a program on the Programs page.
        </p>
      ) : (
        <div className="mt-3 flex flex-col gap-4">
          {plans.map((plan) => (
            <div key={plan.id} className="rounded-xl border border-white/5 bg-background/40 px-4 py-3">
              <div className="flex flex-wrap items-baseline gap-2">
                <p className="text-sm font-extrabold">{plan.name}</p>
                {plan.goal && <span className="rounded-full bg-white/10 px-2.5 py-0.5 text-xs font-bold text-muted">{plan.goal}</span>}
              </div>
              {planExerciseRows(plan).length === 0 ? (
                <p className="mt-2 text-xs text-muted">This plan has no exercises yet.</p>
              ) : (
                <table aria-label={`Exercises in ${plan.name}`} className="mt-2 w-full text-sm">
                  <thead>
                    <tr className="text-left text-xs uppercase tracking-widest text-muted">
                      <th scope="col" className="py-1 pr-4 font-medium">Day</th>
                      <th scope="col" className="py-1 pr-4 font-medium">Exercise</th>
                      <th scope="col" className="py-1 pr-4 font-medium">Sets × reps</th>
                      <th scope="col" className="py-1 pr-4 font-medium">Rest</th>
                      <th scope="col" className="py-1 font-medium"><span className="sr-only">Substitute</span></th>
                    </tr>
                  </thead>
                  <tbody>
                    {planExerciseRows(plan).map(({ dayName, entry }) => (
                      <tr key={entry.id} className="border-t border-white/5">
                        <td className="max-w-32 truncate py-2 pr-4 text-xs text-muted">{dayName}</td>
                        <th scope="row" className="py-2 pr-4 text-left font-bold">{exerciseName(entry.exercise_id)}</th>
                        <td className="py-2 pr-4 tabular-nums">
                          {entry.target_sets} × {entry.rep_min}–{entry.rep_max}
                        </td>
                        <td className="py-2 pr-4 tabular-nums text-muted">{entry.rest_seconds}s</td>
                        <td className="py-2">
                          <PlanSwapControl
                            key={`${plan.id}-${entry.id}-v${plan.version}`}
                            planId={plan.id}
                            planVersion={plan.version}
                            entryId={entry.id}
                            exerciseId={entry.exercise_id}
                            exerciseName={exerciseName(entry.exercise_id)}
                          />
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              )}
            </div>
          ))}
        </div>
      )}
      {plans !== null && plans.length > 0 && (
        <p className="mt-3 text-xs text-muted">
          Swaps only offer published substitutes for that exercise and are recorded per plan — provisional rules are labelled.
        </p>
      )}
    </section>
  );
}
