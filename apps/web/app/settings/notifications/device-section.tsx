"use client";

import { useState, useTransition } from "react";
import type { DeviceToken } from "@/lib/api";
import { registerDevice, unregisterDevice } from "./actions";

/**
 * Device registration sandbox. Real web push requires a service worker and a
 * PushSubscription, which are not wired up in this alpha — so this registers a
 * clearly-labelled sandbox token to exercise the device-registry API, and lets
 * you revoke it again. The label says "sandbox" deliberately: this button does
 * not enable real push delivery.
 */
export function DeviceSection() {
  const [device, setDevice] = useState<DeviceToken | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();

  const register = () => {
    setError(null);
    startTransition(async () => {
      const res = await registerDevice();
      if (res.ok) setDevice(res.value);
      else setError(res.error.message);
    });
  };

  const revoke = () => {
    if (!device) return;
    setError(null);
    startTransition(async () => {
      const res = await unregisterDevice(device.token);
      if (res.ok) setDevice(res.value);
      else setError(res.error.message);
    });
  };

  return (
    <section aria-labelledby="devices-heading" className="rounded-2xl border border-white/10 bg-surface/70 p-6">
      <h2 id="devices-heading" className="text-xl font-bold">
        Devices
      </h2>
      <p className="mt-1 text-sm text-muted">
        Push delivery needs a service worker and a real browser push subscription — neither is wired up in this alpha yet. The
        button below registers a sandbox token against your account to exercise the device API; it does not enable real push.
      </p>

      <div className="mt-4 flex flex-wrap items-center gap-3">
        <button
          type="button"
          onClick={register}
          disabled={pending}
          className="rounded-2xl border border-lime/50 px-5 py-2.5 text-sm font-bold text-lime transition-colors hover:bg-lime/10 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50"
        >
          {pending && !device ? "Registering…" : "Register this browser (sandbox)"}
        </button>
        {device && !device.revoked_at && (
          <button
            type="button"
            onClick={revoke}
            disabled={pending}
            className="rounded-2xl border border-white/20 px-5 py-2.5 text-sm font-bold text-muted transition-colors hover:bg-surface hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50"
          >
            {pending ? "Revoking…" : "Revoke this token"}
          </button>
        )}
      </div>

      {device && (
        <div className="mt-4 rounded-2xl border border-white/10 bg-background/60 p-5" aria-live="polite">
          <p className="text-sm font-bold">
            Sandbox device {device.revoked_at ? <span className="text-muted">(revoked)</span> : <span className="text-lime">(active)</span>}
          </p>
          <dl className="mt-2 grid gap-1 text-xs text-muted">
            <div className="flex gap-2">
              <dt>Token</dt>
              <dd className="break-all font-mono">{device.token}</dd>
            </div>
            <div className="flex gap-2">
              <dt>Platform</dt>
              <dd className="font-mono">{device.platform}</dd>
            </div>
            {device.registered_at && (
              <div className="flex gap-2">
                <dt>Registered</dt>
                <dd>{new Date(device.registered_at).toLocaleString()}</dd>
              </div>
            )}
            {device.revoked_at && (
              <div className="flex gap-2">
                <dt>Revoked</dt>
                <dd>{new Date(device.revoked_at).toLocaleString()}</dd>
              </div>
            )}
          </dl>
        </div>
      )}

      {error && (
        <p role="alert" className="mt-4 rounded-2xl border border-red-400/30 bg-red-400/10 px-5 py-3 text-sm text-red-200">
          {error}
        </p>
      )}
    </section>
  );
}
