import type { Metadata } from "next";

export const metadata: Metadata = {
  title: "Features",
  description:
    "Training, AI coach, camera coaching, nutrition, recovery and social features in RepSense AI — with honest status notes from our private alpha.",
  openGraph: { title: "RepSense AI features", description: "What RepSense AI does — and what is still in development or validation." },
};

type Feature = { name: string; body: string; status?: string };
type Section = { id: string; title: string; intro: string; note?: string; features: Feature[] };

const SECTIONS: Section[] = [
  {
    id: "training",
    title: "Training",
    intro: "The core log is manual-first: fast, exact, and never gated behind AI.",
    features: [
      { name: "Manual workout logging", body: "Sets, reps and weight in kg or lb. Works with no camera, no subscription and no connection." },
      { name: "Custom workout builder", body: "Build your own routines from the exercise catalog instead of following a fixed template." },
      { name: "Adaptive workout generator", body: "Generates sessions from your history and available equipment. Educational suggestions — you stay in control." },
      { name: "Progressive overload engine", body: "Surfaces progression suggestions grounded in your logged sessions." },
      { name: "Personal records & analytics", body: "PR tracking, strength progression charts and training volume analytics." },
      { name: "Workout calendar", body: "Plan sessions ahead and review your training history." },
      { name: "Offline workout mode", body: "Log locally and sync when you reconnect.", status: "in development" },
    ],
  },
  {
    id: "ai-coach",
    title: "AI coach",
    intro: "Coaching grounded in your own training data — educational guidance only, never medical advice.",
    features: [
      { name: "Conversational coach", body: "Text coaching about your training, with monthly turn limits per tier. Voice input is a cloud feature you opt into separately." },
      { name: "Voice-controlled logging", body: "Log sets hands-free. Requires the cloud voice consent; without it the mic stays off.", status: "opt-in" },
      { name: "Coach memory", body: "Lets the coach remember context between sessions so guidance builds on your history. A separate revocable consent.", status: "opt-in" },
      { name: "Weekly performance reports", body: "Summaries of your week generated from your logged data." },
      { name: "Smart exercise substitutions", body: "Alternatives when equipment or joints say no — with manual override always available." },
    ],
  },
  {
    id: "camera",
    title: "Camera coaching",
    intro:
      "On-device pose tracking that requires your explicit camera permission — and is only enabled for exercises that passed independent validation.",
    note: "In validation: camera coaching is being validated exercise by exercise. Tracking thresholds are provisional, cues pause on occlusion, and no accuracy numbers are claimed until validation completes. Video frames are processed in memory on your device; nothing is uploaded under the on-device consent.",
    features: [
      { name: "Live camera coach", body: "Real-time cueing from on-device pose estimation, per validated exercise.", status: "in validation" },
      { name: "Automatic rep counting", body: "Camera-assisted counting alongside manual logging — manual always works.", status: "in validation" },
      { name: "Form correction", body: "Technique cues with explicit abstention when tracking confidence is low.", status: "in validation" },
      { name: "Range of motion & tempo", body: "ROM tracking and lifting tempo analysis where tracking quality allows.", status: "in validation" },
      { name: "AI video form review", body: "Upload a lift clip for cloud review. A separate consent; minutes are metered per tier.", status: "opt-in" },
    ],
  },
  {
    id: "nutrition",
    title: "Nutrition",
    intro: "Log food the way that suits you — estimates are aids, not prescriptions.",
    features: [
      { name: "Food photo analysis", body: "Snap a meal for a nutrition estimate. Photos upload only with the food photo consent and are metered per tier.", status: "opt-in" },
      { name: "Barcode scanner", body: "Look up packaged foods quickly." },
      { name: "Personalized targets", body: "Nutrition targets set from your goals — adjustable, not imposed." },
      { name: "Protein & hydration tracking", body: "Simple daily counters for protein and fluids." },
      { name: "Meal planning assistant", body: "Suggestions that respect your logged preferences." },
    ],
  },
  {
    id: "recovery",
    title: "Recovery",
    intro: "Readiness cues built from your own logs — never a medical assessment.",
    features: [
      { name: "Muscle recovery map", body: "See which muscle groups trained recently and may still be recovering." },
      { name: "Daily readiness assessment", body: "A check-in that tunes the day's suggestions." },
      { name: "Recovery workout generator", body: "Lighter sessions generated when your log says to back off." },
      { name: "Wearable integrations", body: "Import heart-rate and activity data from connected wearables — a separate revocable consent.", status: "opt-in" },
    ],
  },
  {
    id: "social",
    title: "Social",
    intro: "Sharing is explicit, scoped and revocable — nothing is public by default.",
    features: [
      { name: "Friends & accountability", body: "Share streaks and sessions with people you choose." },
      { name: "Trainer sharing", body: "Invite a trainer to view your logged sessions and progress. A dedicated consent you can revoke any time.", status: "opt-in" },
      { name: "Fitness challenges", body: "Opt-in challenges with friends." },
      { name: "Achievements & streaks", body: "Milestones and intelligent streaks that reward consistency, not volume at any cost." },
    ],
  },
];

function StatusBadge({ status }: { status: string }) {
  return (
    <span className="ml-2 rounded-md border border-white/15 px-2 py-0.5 align-middle text-xs font-bold text-muted">
      {status}
    </span>
  );
}

export default function Features() {
  return (
    <main id="main" className="mx-auto flex w-full max-w-5xl flex-1 flex-col gap-16 px-6 py-16">
      <header className="flex flex-col gap-3">
        <p className="text-sm uppercase tracking-widest text-muted">Features</p>
        <h1 className="text-4xl font-extrabold leading-tight sm:text-5xl">
          What RepSense AI does<span className="text-lime">.</span>
        </h1>
        <p className="max-w-2xl text-lg text-muted">
          We are honest about status: features marked <span className="font-bold">opt-in</span> need a specific consent,
          and those marked <span className="font-bold">in validation</span> or <span className="font-bold">in
          development</span> are not finished. Nothing here is a medical claim.
        </p>
      </header>

      {SECTIONS.map((section) => (
        <section key={section.id} aria-labelledby={section.id} className="flex flex-col gap-5">
          <div className="flex flex-col gap-2">
            <h2 id={section.id} className="text-2xl font-extrabold">
              {section.title}
            </h2>
            <p className="max-w-3xl text-muted">{section.intro}</p>
            {section.note && (
              <p className="max-w-3xl rounded-2xl border border-lime/30 bg-lime/5 px-5 py-3 text-sm text-muted">
                {section.note}
              </p>
            )}
          </div>
          <ul className="grid gap-4 sm:grid-cols-2">
            {section.features.map((f) => (
              <li key={f.name} className="rounded-2xl border border-white/10 bg-surface/70 p-5">
                <h3 className="font-bold text-lime">
                  {f.name}
                  {f.status && <StatusBadge status={f.status} />}
                </h3>
                <p className="mt-1.5 text-sm text-muted">{f.body}</p>
              </li>
            ))}
          </ul>
        </section>
      ))}
    </main>
  );
}
