import { Suspense } from "react";
import Link from "next/link";
import { cookies } from "next/headers";
import type { Metadata } from "next";
import { ApiError, getEntitlement, listConsents, type ConsentState, type Entitlement } from "@/lib/api";
import { ConsentToggles } from "./consent-toggles";
import { ExportSection } from "./export-section";
import { DeleteSection } from "./delete-section";

export const metadata: Metadata = {
  title: "Privacy center — RepSense AI",
  description: "Review and revoke data consents, export your data, or delete your account.",
};

const SESSION_COOKIE = "session";

function SignInRequired() {
  return (
    <section aria-labelledby="signed-out" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
      <h2 id="signed-out" className="text-xl font-bold">
        Sign in required
      </h2>
      <p className="mt-2 text-sm text-muted">
        The privacy center manages the data attached to your account, so it needs an active session. There is no public sign-in flow
        in this alpha yet — if you reached this page, your session has expired or was never created. Use the app to sign in, then
        return here.
      </p>
      <p className="mt-3 text-sm text-muted">
        Nothing on this page can be shown or changed until then — your consents, exports and deletion requests all require a
        verified session token.
      </p>
    </section>
  );
}

function ApiDown({ message }: { message: string }) {
  return (
    <section role="alert" className="rounded-2xl border border-red-400/30 bg-red-400/10 p-6">
      <h2 className="text-xl font-bold text-red-300">Privacy service unavailable</h2>
      <p className="mt-2 text-sm text-red-200">{message}</p>
      <p className="mt-2 text-sm text-muted">Your settings are unchanged. Reload the page to try again.</p>
    </section>
  );
}

function Loading() {
  return (
    <div className="flex flex-col gap-4" aria-busy="true" aria-label="Loading privacy settings">
      {[0, 1].map((i) => (
        <div key={i} className="h-32 animate-pulse rounded-2xl border border-white/10 bg-surface/40" />
      ))}
    </div>
  );
}

async function PrivacyData() {
  const token = (await cookies()).get(SESSION_COOKIE)?.value;
  if (!token) return <SignInRequired />;

  let consents: ConsentState[];
  let entitlement: Entitlement | null = null;
  try {
    const res = await listConsents(token);
    consents = res.data;
    // Entitlement is nice-to-have context for the page header; a failure here
    // should not block the consent controls.
    entitlement = await getEntitlement(token)
      .then((r) => r.data)
      .catch(() => null);
  } catch (e) {
    return <ApiDown message={e instanceof ApiError ? e.message : "The privacy service could not be reached."} />;
  }

  return (
    <div className="flex flex-col gap-10">
      {entitlement && (
        <p className="w-fit rounded-2xl border border-white/10 bg-surface/70 px-5 py-2.5 text-sm text-muted">
          Signed in on the <span className="font-bold text-lime">{entitlement.tier}</span> tier
          {entitlement.expires_at ? ` — renews ${new Date(entitlement.expires_at).toLocaleDateString()}` : ""}.
        </p>
      )}
      <ConsentToggles initial={consents} />
      <ExportSection />
      <DeleteSection />
    </div>
  );
}

export default function PrivacySettings() {
  return (
    <main id="main" className="mx-auto flex w-full max-w-4xl flex-1 flex-col gap-8 px-6 py-16">
      <header className="flex flex-col gap-3">
        <nav aria-label="Breadcrumb">
          <Link
            href="/"
            className="text-sm text-muted underline-offset-4 transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
          >
            ← RepSense AI
          </Link>
        </nav>
        <p className="text-sm uppercase tracking-widest text-muted">Settings</p>
        <h1 className="text-4xl font-extrabold leading-tight sm:text-5xl">
          Privacy center<span className="text-lime">.</span>
        </h1>
        <p className="max-w-2xl text-lg text-muted">
          One place for every choice about your data: what you allow, what you can take with you, and how to leave.
        </p>
      </header>

      <Suspense fallback={<Loading />}>
        <PrivacyData />
      </Suspense>
    </main>
  );
}
