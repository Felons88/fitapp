import type { Metadata } from "next";
import Link from "next/link";
import { DraftBanner, NeedsReview } from "@/app/_components/draft-banner";

export const metadata: Metadata = {
  title: "Terms of service",
  description: "Draft terms of service for RepSense AI — the service, subscriptions, acceptable use and disclaimers.",
  openGraph: { title: "RepSense AI terms of service (draft)", description: "Draft terms pending legal review." },
};

const SUPPORT_EMAIL = "support@repsense.ai";

function Section({ id, title, review, children }: { id: string; title: string; review?: boolean; children: React.ReactNode }) {
  return (
    <section aria-labelledby={id} className="flex flex-col gap-3">
      <h2 id={id} className="text-2xl font-extrabold">
        {title}
        {review && <NeedsReview />}
      </h2>
      {children}
    </section>
  );
}

export default function Terms() {
  return (
    <main id="main" className="mx-auto flex w-full max-w-4xl flex-1 flex-col gap-10 px-6 py-16">
      <header className="flex flex-col gap-4">
        <p className="text-sm uppercase tracking-widest text-muted">Legal</p>
        <h1 className="text-4xl font-extrabold leading-tight sm:text-5xl">
          Terms of service<span className="text-lime">.</span>
        </h1>
        <DraftBanner />
      </header>

      <Section id="service" title="1. The service">
        <p className="text-sm leading-relaxed text-muted">
          RepSense AI is a workout tracker and AI coach in private alpha. It provides manual workout logging, optional
          on-device camera coaching, and opt-in cloud features such as voice coaching, food photo analysis and video form
          review.
        </p>
        <p className="text-sm leading-relaxed text-muted">
          <span className="font-bold text-foreground">Coaching is educational only.</span> Nothing in the app is medical
          advice, diagnosis or treatment, and camera coaching is not a safety guarantee. Camera features are still in
          validation: tracking thresholds are provisional and cues pause when tracking quality drops. Consult a qualified
          professional before changing your training or diet.
        </p>
      </Section>

      <Section id="eligibility" title="2. Accounts and eligibility" review>
        <p className="text-sm leading-relaxed text-muted">
          Accounts are created in the mobile app. The minimum age and full eligibility rules for this draft have not been
          finalized and are pending legal review.
        </p>
      </Section>

      <Section id="subscriptions" title="3. Subscriptions and usage limits">
        <p className="text-sm leading-relaxed text-muted">
          Nothing is on sale yet. The proposed Free, Pro and Elite tiers differ only in monthly AI usage limits — cloud
          voice seconds, coach text turns, food photo requests, video review minutes and equipment scans — enforced
          server-side and reset each calendar month (UTC). Manual workout logging, on-device rep counting and local timers
          are never metered. Final prices, billing terms, renewal and refund rules are to be determined and marked for
          legal review.
          <NeedsReview />
        </p>
      </Section>

      <Section id="acceptable-use" title="4. Acceptable use">
        <p className="text-sm leading-relaxed text-muted">
          You agree not to misuse the service: no attempting to access another user&apos;s data, no abusive or unlawful
          content in uploads, no interfering with the service, and no submitting content you have no right to share.
          Detailed prohibited-conduct language is standard and marked for legal review.
          <NeedsReview />
        </p>
      </Section>

      <Section id="your-data" title="5. Your data and consents">
        <p className="text-sm leading-relaxed text-muted">
          Optional processing — cloud voice, food photos, video review, coach memory, analytics, trainer sharing, wearable
          sync — is off unless you enable it in the privacy center, and each consent can be revoked at any time. You can
          export your data or delete your account from the same place. See the{" "}
          <Link href="/legal/privacy" className="text-lime underline-offset-4 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime">
            privacy policy
          </Link>{" "}
          for how data is handled.
        </p>
      </Section>

      <Section id="ip" title="6. Intellectual property" review>
        <p className="text-sm leading-relaxed text-muted">
          The service, its design and content are owned by the operator; your logged data and uploaded content remain yours.
          License grants in both directions use standard language marked for legal review.
        </p>
      </Section>

      <Section id="disclaimers" title="7. Disclaimers and liability" review>
        <p className="text-sm leading-relaxed text-muted">
          The service is provided &quot;as is&quot; during the alpha, without warranties of any kind. AI-generated coaching,
          tracking metrics and nutrition estimates can be wrong and are provided for information only. Limitation-of-liability
          and warranty-disclaimer wording requires jurisdiction-specific review and is intentionally not finalized here.
        </p>
      </Section>

      <Section id="termination" title="8. Termination">
        <p className="text-sm leading-relaxed text-muted">
          You can stop using the service and delete your account at any time from the privacy center — deletion tombstones
          the account immediately and a background job then removes your data. We may suspend access for abuse or security
          reasons; specifics are marked for legal review.
          <NeedsReview />
        </p>
      </Section>

      <Section id="law" title="9. Governing law and disputes" review>
        <p className="text-sm leading-relaxed text-muted">
          The governing law, venue and any dispute-resolution process have not been chosen for this draft. No arbitration
          clause or class-action waiver is included; whether either belongs here is a decision for qualified counsel.
        </p>
      </Section>

      <Section id="contact-terms" title="10. Changes and contact">
        <p className="text-sm leading-relaxed text-muted">
          These terms will be revised before any public launch. Questions:{" "}
          <a href={`mailto:${SUPPORT_EMAIL}`} className="text-lime underline-offset-4 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime">
            {SUPPORT_EMAIL}
          </a>
          .
        </p>
      </Section>
    </main>
  );
}
