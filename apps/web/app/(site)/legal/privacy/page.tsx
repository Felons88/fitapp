import type { Metadata } from "next";
import { DraftBanner, NeedsReview } from "@/app/_components/draft-banner";
import { CONSENT_PURPOSES, PRIVACY_POLICY_VERSION } from "@/lib/api";

export const metadata: Metadata = {
  title: "Privacy policy",
  description: "Draft privacy policy for RepSense AI — what data is processed, the consent model, export and deletion.",
  openGraph: { title: "RepSense AI privacy policy (draft)", description: "Draft privacy policy pending legal review." },
};

const SUPPORT_EMAIL = "support@repsense.ai";

/** Consent purposes as implemented in packages/contracts ConsentPurpose and the privacy center toggles. */
const PURPOSE_COPY: Record<(typeof CONSENT_PURPOSES)[number], { label: string; body: string }> = {
  camera_local: {
    label: "On-device camera tracking",
    body: "Pose estimation runs locally on your device for exercises under validation. Frames are processed in memory and are not uploaded under this consent.",
  },
  voice_cloud: {
    label: "Cloud voice processing",
    body: "Voice commands are sent to our cloud for transcription so you can log hands-free. Off means the mic stays disabled.",
  },
  food_photo_cloud: {
    label: "Food photo analysis",
    body: "Meal photos are uploaded for nutrition estimates and processed for your account only.",
  },
  video_cloud: {
    label: "Cloud form review",
    body: "Lift clips are uploaded so the coach can comment on your technique. Off keeps all video on-device.",
  },
  coach_memory: {
    label: "Coach memory",
    body: "Lets your coach retain context between sessions. Off resets to a stateless coach.",
  },
  analytics: {
    label: "Product analytics",
    body: "Anonymized usage metrics for finding bugs and improving the app. Never includes workout content, media, transcripts or health values.",
  },
  trainer_share: {
    label: "Trainer sharing",
    body: "Lets a trainer you invite view your logged sessions and progress. Revocable at any time.",
  },
  wearable_sync: {
    label: "Wearable sync",
    body: "Imports heart-rate and activity data from connected wearables into your training log.",
  },
};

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

export default function PrivacyPolicy() {
  return (
    <main id="main" className="mx-auto flex w-full max-w-4xl flex-1 flex-col gap-10 px-6 py-16">
      <header className="flex flex-col gap-4">
        <p className="text-sm uppercase tracking-widest text-muted">Legal</p>
        <h1 className="text-4xl font-extrabold leading-tight sm:text-5xl">
          Privacy policy<span className="text-lime">.</span>
        </h1>
        <p className="text-sm text-muted">Policy version {PRIVACY_POLICY_VERSION} — the version recorded against every consent.</p>
        <DraftBanner />
      </header>

      <Section id="who" title="1. Who we are" review>
        <p className="text-sm leading-relaxed text-muted">
          RepSense AI is a workout tracker and AI coach currently in private alpha. The legal entity that acts as data
          controller, its registered address, and any EU/UK representative have not been finalized — this section is a
          placeholder pending qualified legal review.
        </p>
      </Section>

      <Section id="data" title="2. Data we process">
        <p className="text-sm leading-relaxed text-muted">As implemented today, the service processes:</p>
        <ul className="flex list-disc flex-col gap-1.5 pl-6 text-sm text-muted">
          <li>Account and profile information you provide when registering.</li>
          <li>Training data you log: workouts, sets, rep events, and derived progress metrics.</li>
          <li>Consent records: the purpose, your choice, the policy version and when it was recorded.</li>
          <li>Entitlement and usage metering: monthly counters for cloud voice seconds, coach text turns, food photo requests, video review minutes and equipment scans.</li>
          <li>Content you explicitly opt in to send: voice audio for transcription, meal photos for nutrition analysis, lift clips for form review.</li>
        </ul>
        <p className="text-sm leading-relaxed text-muted">
          Camera coaching runs pose estimation on-device: frames are processed in memory and are not transmitted or stored
          unless you separately opt in to cloud form review.
        </p>
      </Section>

      <Section id="consents" title="3. Consent purposes">
        <p className="text-sm leading-relaxed text-muted">
          Every optional use of your data is off unless you turn it on in the privacy center, and each consent can be revoked
          at any time. Revoking stops future processing for that purpose. The implemented purposes are:
        </p>
        <ul className="flex flex-col gap-3">
          {CONSENT_PURPOSES.map((p) => (
            <li key={p} className="rounded-2xl border border-white/10 bg-surface/70 p-4">
              <h3 className="text-sm font-bold">
                {PURPOSE_COPY[p].label} <code className="font-mono text-xs text-muted">({p})</code>
              </h3>
              <p className="mt-1 text-sm text-muted">{PURPOSE_COPY[p].body}</p>
            </li>
          ))}
        </ul>
      </Section>

      <Section id="bases" title="4. Legal bases" review>
        <p className="text-sm leading-relaxed text-muted">
          The intended bases are performance of the contract for core tracking, and your consent for each opt-in purpose
          above. The exact characterization for each jurisdiction (including GDPR lawful bases and any legitimate-interest
          claims) has not been reviewed by counsel and is marked for revision.
        </p>
      </Section>

      <Section id="sharing" title="5. Sharing and processors" review>
        <p className="text-sm leading-relaxed text-muted">
          We do not sell your data. Cloud voice, food photo and video processing use third-party providers only when you
          opt in to the matching consent; the list of sub-processors and their locations is not yet finalized and will be
          published here before launch. A trainer you invite can view shared training data until you revoke the trainer_share
          consent.
        </p>
      </Section>

      <Section id="retention" title="6. Retention and deletion">
        <p className="text-sm leading-relaxed text-muted">
          You can request account deletion from the privacy center at any time. When you confirm, your account is tombstoned
          immediately and a background job then deletes your data — including derived assets and vendor-side copies — and
          reports a status of tombstoned → processing → completed (or failed, which we resolve). Specific retention windows
          for backups and logs have not been finalized and are marked for legal review.
          <NeedsReview />
        </p>
      </Section>

      <Section id="export" title="7. Your rights and data export">
        <p className="text-sm leading-relaxed text-muted">
          The privacy center offers a one-tap export that bundles your profile, workouts, sets, rep events, consent history,
          entitlement and usage as JSON. You can also revoke any consent or request deletion there. Other rights —
          access, rectification, restriction, portability, objection — are honored by emailing{" "}
          <a href={`mailto:${SUPPORT_EMAIL}`} className="text-lime underline-offset-4 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime">
            {SUPPORT_EMAIL}
          </a>
          . Region-specific rights language (GDPR, UK GDPR, CCPA/CPRA and others) is pending legal review.
          <NeedsReview />
        </p>
      </Section>

      <Section id="transfers" title="8. International transfers" review>
        <p className="text-sm leading-relaxed text-muted">
          The regions where data is stored and the transfer mechanisms used (e.g. SCCs) have not been finalized for this
          draft and will be specified before launch.
        </p>
      </Section>

      <Section id="security" title="9. Security">
        <p className="text-sm leading-relaxed text-muted">
          Access to user data is scoped per account and enforced server-side; destructive actions such as deletion require a
          recent sign-in. Deletion and consent changes are processed through an auditable event log. A formal security
          description (encryption standards, incident process) is marked for legal review.
          <NeedsReview />
        </p>
      </Section>

      <Section id="children" title="10. Children" review>
        <p className="text-sm leading-relaxed text-muted">
          The minimum age for using RepSense AI has not been finalized in this draft.
        </p>
      </Section>

      <Section id="changes" title="11. Changes and contact">
        <p className="text-sm leading-relaxed text-muted">
          When this policy changes we record a new policy version; consents are tied to the version you saw when you chose.
          Questions:{" "}
          <a href={`mailto:${SUPPORT_EMAIL}`} className="text-lime underline-offset-4 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime">
            {SUPPORT_EMAIL}
          </a>
          .
        </p>
      </Section>
    </main>
  );
}
