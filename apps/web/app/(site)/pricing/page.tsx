import type { Metadata } from "next";
import { NEVER_METERED, tierViewModels } from "@/lib/pricing";

export const metadata: Metadata = {
  title: "Pricing",
  description: "Proposed Free, Pro and Elite tiers for RepSense AI, with the real monthly limits each plan carries.",
  openGraph: { title: "RepSense AI pricing", description: "Proposed Free, Pro and Elite tiers with honest monthly limits." },
};

const tiers = tierViewModels();

export default function Pricing() {
  return (
    <main id="main" className="mx-auto flex w-full max-w-5xl flex-1 flex-col gap-12 px-6 py-16">
      <header className="flex flex-col gap-3">
        <p className="text-sm uppercase tracking-widest text-muted">Pricing</p>
        <h1 className="text-4xl font-extrabold leading-tight sm:text-5xl">
          Proposed tiers<span className="text-lime">.</span>
        </h1>
        <p className="max-w-2xl text-lg text-muted">
          RepSense AI is in private alpha and nothing is on sale yet. Below are the proposed monthly limits each tier would
          carry — the same numbers the API enforces in its metering seed.
        </p>
      </header>

      <section aria-label="Always included" className="rounded-2xl border border-lime/30 bg-lime/5 p-6">
        <h2 className="text-lg font-bold text-lime">Always free, on every tier</h2>
        <ul className="mt-3 grid gap-2 sm:grid-cols-2">
          {NEVER_METERED.map((item) => (
            <li key={item} className="flex items-start gap-2 text-sm text-muted">
              <span aria-hidden className="mt-0.5 text-lime">✓</span>
              {item}
            </li>
          ))}
        </ul>
      </section>

      <section aria-label="Tiers" className="grid gap-4 lg:grid-cols-3">
        <h2 className="sr-only">Subscription tiers</h2>
        {tiers.map((tier) => (
          <article key={tier.id} className="flex flex-col gap-5 rounded-2xl border border-white/10 bg-surface/70 p-6">
            <header className="flex items-baseline justify-between gap-2">
              <h3 className="text-2xl font-extrabold">{tier.name}</h3>
              <p className="text-sm font-bold text-muted">
                <span className="text-2xl font-extrabold text-foreground">{tier.price}</span> / month
              </p>
            </header>
            <p className="text-sm text-muted">{tier.tagline}</p>

            <ul className="flex flex-col gap-2">
              {tier.included.map((item) => (
                <li key={item} className="flex items-start gap-2 text-sm">
                  <span aria-hidden className="mt-0.5 text-lime">✓</span>
                  {item}
                </li>
              ))}
              {tier.excluded.map((item) => (
                <li key={item} className="flex items-start gap-2 text-sm text-muted/70">
                  <span aria-hidden className="mt-0.5">—</span>
                  {item}
                </li>
              ))}
            </ul>

            <p className="mt-auto rounded-xl border border-white/10 px-4 py-2.5 text-xs text-muted">
              Not purchasable yet — the mobile app is still in private alpha.
            </p>
          </article>
        ))}
      </section>

      <p className="max-w-3xl text-xs leading-relaxed text-muted/80">
        * Proposed pricing and limits. These figures come from the metering design (ADR-0010) and the{" "}
        <code className="font-mono">tier_limits</code> seed — they have not been market-validated and may change before any
        public launch. Monthly allowances reset each calendar month (UTC). Manual workout logging, on-device rep counting and
        local timers are never metered on any tier.
      </p>
    </main>
  );
}
