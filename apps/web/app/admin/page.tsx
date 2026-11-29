import { Suspense } from "react";
import { headers } from "next/headers";

async function Role() {
  const role = (await headers()).get("x-admin-role");
  return <span className="text-lime">{role}</span>;
}

export default function AdminHome() {
  return (
    <main className="mx-auto max-w-3xl p-8">
      <h1 className="text-3xl font-extrabold">Administration</h1>
      <p className="mt-2 text-muted">
        Signed in with role{" "}
        <Suspense fallback={<span>…</span>}>
          <Role />
        </Suspense>
        . Admin modules (F50) are not implemented yet.
      </p>
    </main>
  );
}
