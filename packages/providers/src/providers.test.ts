import { describe, expect, it } from 'vitest';
import { SandboxBilling, SandboxEmail, SandboxLlm, SandboxPush, SandboxStorage, SandboxWearable } from './index.js';

describe('sandbox provider adapters', () => {
  it('every adapter is labeled sandbox with a disclosure note', () => {
    for (const p of [new SandboxPush(), new SandboxLlm(), new SandboxBilling(), new SandboxStorage(), new SandboxEmail()]) {
      expect(p.status().adapter).toBe('sandbox');
      expect(p.status().note).toMatch(/not a verified production integration/i);
    }
  });
  it('push records intent but never claims delivery', async () => {
    const p = new SandboxPush();
    const r = await p.send('tok', { title: 'x', body: 'y' });
    expect(r.delivered).toBe(false);
    await expect(p.send('', { title: 'x', body: 'y' })).rejects.toThrow();
  });
  it('llm output is visibly marked as sandbox', async () => {
    const r = await new SandboxLlm().complete({ system: 's', user: 'u' });
    expect(r.sandbox).toBe(true);
    expect(r.text).toMatch(/^\[sandbox\]/);
  });
  it('billing never upgrades a tier', async () => {
    expect((await new SandboxBilling().verifyPurchase('u', 'receipt')).tier).toBe('free');
  });
  it('storage purges by owner prefix only', async () => {
    const s = new SandboxStorage();
    await s.put('u1/a', new Uint8Array(3), 'x');
    await s.put('u2/b', new Uint8Array(3), 'x');
    expect((await s.purgeOwner('u1/')).objects).toBe(1);
    expect((await s.purgeOwner('u1/')).objects).toBe(0);
  });
  it('email validates addresses', async () => {
    await expect(new SandboxEmail().send('nope', 't')).rejects.toThrow();
  });
});
  it('wearable: sandbox labeled, auth gate, pulls only newer samples', async () => {
    const w = new SandboxWearable();
    expect(w.status().adapter).toBe('sandbox');
    expect((await w.authorize('')).authorized).toBe(false);
    w.samples.push({ kind: 'sleep_hours', value: 7.5, at: '2026-11-20T07:00:00Z', source: 'sandbox' });
    w.samples.push({ kind: 'resting_hr', value: 55, at: '2026-11-28T07:00:00Z', source: 'sandbox' });
    const got = await w.pull('u', '2026-11-25T00:00:00Z');
    expect(got).toHaveLength(1);
    expect(got[0]).toMatchObject({ kind: 'resting_hr', source: 'sandbox' });
  });
