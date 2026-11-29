import { describe, expect, it } from 'vitest';
import { OpenFoodFactsLookup, SandboxBilling, SandboxEmail, SandboxFoodPhoto, SandboxLlm, SandboxPush, SandboxStorage, SandboxVoiceSession, SandboxWearable, SandboxEquipmentClassifier, SandboxErrorReporter } from './index.js';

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

describe('OpenFoodFactsLookup (F32)', () => {
  const stubFetch = (body: unknown, ok = true) => (async () => ({ ok, json: async () => body })) as unknown as typeof fetch;

  it('maps a live API product into FoodItem with attribution', async () => {
    const off = new OpenFoodFactsLookup('https://off.test', stubFetch({
      status: 1,
      product: { product_name: 'Test Bar', brands: 'Acme', serving_quantity: 45, code: '123', nutriments: { 'energy-kcal_100g': 400, proteins_100g: 12, carbohydrates_100g: 50, fat_100g: 15 } },
    }));
    const item = await off.barcode('123');
    expect(item?.name).toBe('Test Bar');
    expect(item?.per100g.proteinG).toBe(12);
    expect(item?.source).toBe('openfoodfacts');
    expect(off.status().adapter).toBe('live');
  });
  it('returns null for unknown barcode and non-OK responses', async () => {
    const off = new OpenFoodFactsLookup('https://off.test', stubFetch({ status: 0 }));
    expect(await off.barcode('999')).toBeNull();
    const off404 = new OpenFoodFactsLookup('https://off.test', stubFetch({}, false));
    expect(await off404.barcode('999')).toBeNull();
  });
  it('search maps up to 10 products', async () => {
    const off = new OpenFoodFactsLookup('https://off.test', stubFetch({ products: Array.from({ length: 15 }, (_, i) => ({ product_name: `P${i}`, code: `${i}`, nutriments: {} })) }));
    const r = await off.search('bars');
    expect(r).toHaveLength(10);
    expect(r[0]!.name).toBe('P0');
  });
});

describe('SandboxFoodPhoto (F31)', () => {
  it('is labeled sandbox and never fabricates detections', async () => {
    const p = new SandboxFoodPhoto();
    expect(p.status().adapter).toBe('sandbox');
    const r = await p.analyze('img-1');
    expect(r.items).toEqual([]);
    expect(r.sandbox).toBe(true);
    await expect(p.analyze('')).rejects.toThrow();
  });
});

describe('SandboxVoiceSession (F02)', () => {
  it('is labeled sandbox, denies free tier, never mints a real token', async () => {
    const v = new SandboxVoiceSession();
    expect(v.status().adapter).toBe('sandbox');
    const s = await v.createSession({ userId: 'u1', entitlement: 'pro' });
    expect(s.clientToken).toBeNull();
    expect(s.sandbox).toBe(true);
    await expect(v.createSession({ userId: 'u1', entitlement: 'free' })).rejects.toThrow(/pro or elite/);
  });
});

describe('SandboxEquipmentClassifier (F15)', () => {
  it('is labeled sandbox and returns no fabricated detections', async () => {
    const c = new SandboxEquipmentClassifier();
    expect(c.status().adapter).toBe('sandbox');
    const r = await c.classify('img');
    expect(r.candidates).toEqual([]);
    expect(r.sandbox).toBe(true);
  });
});

describe('SandboxErrorReporter', () => {
  it('buffers events honestly, never claims delivery', async () => {
    const r = new SandboxErrorReporter();
    const e = await r.capture(new Error('boom'), { screen: 'train' });
    expect(e.delivered).toBe(false);
    expect(await r.flush()).toBe(1);
    expect(r.status().adapter).toBe('sandbox');
  });
});
