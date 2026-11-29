import Link from "next/link";

const pillars = [
  { title: "Manual-first logging", body: "Sets, reps and weight in kg or lb. Works without a camera, a subscription or a connection." },
  { title: "Camera coaching, per exercise", body: "On-device pose tracking is enabled only for exercises that passed independent validation." },
  { title: "You stay in control", body: "Cloud voice and photo processing are opt-in, revocable, and deletable from the privacy center." },
];

export default function Home() {
  return (
    <main id="main" className="mx-auto flex w-full max-w-5xl flex-1 flex-col gap-16 px-6 py-16">
      <section className="flex flex-col gap-6">
        <p className="text-sm uppercase tracking-widest text-muted">Intelligent fitness</p>
        <h1 className="max-w-3xl text-5xl font-extrabold leading-tight sm:text-6xl">
          Train with data you can trust<span className="text-lime">.</span>
        </h1>
        <p className="max-w-2xl text-lg text-muted">
          A workout tracker and AI coach that is honest about what it can measure. Educational coaching only — not medical advice.
        </p>
        <p className="w-fit rounded-2xl border border-white/10 bg-surface/70 px-5 py-3 text-sm text-muted">
          Private alpha. Mobile apps are not publicly available yet.
        </p>
        <div className="flex flex-wrap gap-4">
          <Link
            href="/features"
            className="rounded-2xl bg-lime px-5 py-3 text-sm font-extrabold text-background transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
          >
            Explore features
          </Link>
          <Link
            href="/pricing"
            className="rounded-2xl border border-white/15 px-5 py-3 text-sm font-extrabold text-foreground transition-colors hover:border-lime/50 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
          >
            See proposed pricing
          </Link>
        </div>
      </section>

      <section aria-labelledby="pillars" className="grid gap-4 sm:grid-cols-3">
        <h2 id="pillars" className="sr-only">Principles</h2>
        {pillars.map((p) => (
          <article key={p.title} className="rounded-2xl border border-white/10 bg-surface/70 p-6">
            <h3 className="mb-2 text-lg font-bold text-lime">{p.title}</h3>
            <p className="text-sm text-muted">{p.body}</p>
          </article>
        ))}
      </section>
    </main>
  );
}
