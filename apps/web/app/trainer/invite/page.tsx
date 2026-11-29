import type { Metadata } from "next";
import { InviteForm } from "./invite-form";

export const metadata: Metadata = {
  title: "Invite client",
  description: "Invite a client by user id — the link stays pending until they accept.",
};

export default function TrainerInvitePage() {
  return (
    <div className="flex flex-col gap-6">
      <header>
        <p className="text-sm uppercase tracking-widest text-muted">Trainer portal</p>
        <h1 className="mt-1 text-3xl font-extrabold sm:text-4xl">
          Invite client<span className="text-lime">.</span>
        </h1>
        <p className="mt-2 max-w-2xl text-sm text-muted">
          Invites open a pending link the client controls. By default you see activity counts — workouts, last active
          date and streak. Session-level detail appears only if the client enables it, and progress photos or body
          measurements are never shared with trainers.
        </p>
      </header>

      <InviteForm />
    </div>
  );
}
