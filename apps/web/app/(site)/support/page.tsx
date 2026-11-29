import type { Metadata } from "next";
import Link from "next/link";

export const metadata: Metadata = {
  title: "Support",
  description: "Answers about privacy, offline use and subscriptions for RepSense AI, plus how to export or delete your data.",
  openGraph: { title: "RepSense AI support", description: "FAQ, data deletion instructions and contact." },
};

const SUPPORT_EMAIL = "support@repsense.ai";

const FAQ: { q: string; a: React.ReactNode }[] = [
  {
    q: "Is my workout data private?",
    a: "Your sessions, sets and coach history are tied to your account and only readable by you (or a trainer you explicitly invite). Every optional use of your data — cloud voice, food photos, video review, coach memory, analytics, trainer sharing, wearable sync — is off unless you turn it on in the privacy center, and each consent can be revoked at any time.",
  },
  {
    q: "Does the camera send my video to the cloud?",
    a: "No. Camera coaching runs pose estimation on-device; frames are processed in memory and are not uploaded under the on-device consent. Uploading a lift clip for AI form review is a separate consent (video_cloud) that stays off unless you enable it. Camera coaching also requires your OS camera permission and is only enabled for exercises still in validation.",
  },
  {
    q: "Does RepSense AI work offline?",
    a: "Manual logging is local-first and works without a connection. A dedicated offline mode with encrypted local queue and sync-on-reconnect is in development. Cloud features — voice coaching, food photo analysis, video review — need a connection by definition.",
  },
  {
    q: "How do subscriptions work?",
    a: "They don't yet — the app is in private alpha and nothing is on sale. The proposed Free, Pro and Elite tiers differ only in monthly AI usage limits (voice minutes, coach turns, food photos, video review, equipment scans); manual logging is never metered. See the pricing page for the current proposal.",
  },
  {
    q: "What analytics do you collect?",
    a: "Product analytics is an opt-in consent. When enabled it is limited to anonymized usage metrics — never workout content, media, transcripts or health values. With the consent off, no analytics are sent.",
  },
  {
    q: "Can I export my data?",
    a: "Yes. The privacy center has a one-tap export that bundles your profile, workouts, sets, rep events, consent history, entitlement and usage as JSON.",
  },
  {
    q: "Where is my data processed?",
    a: "Core tracking runs on your device and syncs to your account. Cloud processing only happens for the specific opt-in consents you enable — voice transcription, food photo analysis, video form review — each metered against your tier's monthly limits.",
  },
];

export default function Support() {
  return (
    <main id="main" className="mx-auto flex w-full max-w-4xl flex-1 flex-col gap-12 px-6 py-16">
      <header className="flex flex-col gap-3">
        <p className="text-sm uppercase tracking-widest text-muted">Support</p>
        <h1 className="text-4xl font-extrabold leading-tight sm:text-5xl">
          Questions, answered honestly<span className="text-lime">.</span>
        </h1>
        <p className="max-w-2xl text-lg text-muted">
          Straight answers about privacy, offline use and subscriptions — plus how to take your data with you or delete it.
        </p>
      </header>

      <section aria-labelledby="faq" className="flex flex-col gap-4">
        <h2 id="faq" className="text-2xl font-extrabold">
          Frequently asked questions
        </h2>
        <div className="flex flex-col gap-3">
          {FAQ.map((item) => (
            <details key={item.q} className="group rounded-2xl border border-white/10 bg-surface/70 p-5 open:border-lime/30">
              <summary className="cursor-pointer list-none font-bold transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime group-open:text-lime [&::-webkit-details-marker]:hidden">
                {item.q}
              </summary>
              <p className="mt-3 text-sm leading-relaxed text-muted">{item.a}</p>
            </details>
          ))}
        </div>
      </section>

      <section aria-labelledby="delete-account" className="flex flex-col gap-4 rounded-2xl border border-white/10 bg-surface/70 p-6">
        <h2 id="delete-account" className="text-2xl font-extrabold">
          Deleting your account
        </h2>
        <p className="text-sm leading-relaxed text-muted">
          Account deletion is permanent and is performed from the privacy center inside the app:
        </p>
        <ol className="flex list-decimal flex-col gap-2 pl-6 text-sm text-muted">
          <li>Sign in to the mobile app and open Settings → Privacy center.</li>
          <li>Scroll to the delete section and type <code className="font-mono text-foreground">DELETE</code> to confirm.</li>
          <li>
            For your security the API may ask you to sign in again recently before accepting the request.
          </li>
          <li>
            The request is recorded immediately (your account is tombstoned) and a background worker then removes your data,
            including derived assets and vendor-side copies. You can see the request status in the privacy center.
          </li>
        </ol>
        <p className="text-sm text-muted">
          Prefer to keep the account but take your data? Use the export in the same privacy center instead.
        </p>
      </section>

      <section aria-labelledby="contact" className="flex flex-col gap-3">
        <h2 id="contact" className="text-2xl font-extrabold">
          Contact
        </h2>
        <p className="text-sm text-muted">
          Email us at{" "}
          <a
            href={`mailto:${SUPPORT_EMAIL}`}
            className="font-bold text-lime underline-offset-4 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
          >
            {SUPPORT_EMAIL}
          </a>
          . There is no ticket system or chat in this alpha — email only.
        </p>
        <p className="text-sm text-muted">
          Legal documents:{" "}
          <Link href="/legal/privacy" className="text-lime underline-offset-4 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime">
            Privacy policy
          </Link>{" "}
          ·{" "}
          <Link href="/legal/terms" className="text-lime underline-offset-4 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime">
            Terms of service
          </Link>
        </p>
      </section>
    </main>
  );
}
