import { randomUUID } from 'node:crypto';

/**
 * Typed provider interfaces + sandbox adapters (AGENTS.md rule: missing credentials never block
 * unrelated work, but sandbox adapters MUST be labeled and can never pretend to be real).
 * Wire real adapters behind the same interfaces when keys land in orchestrator/blockers.json.
 */
export type ProviderStatus = { adapter: 'sandbox' | 'live'; provider: string; note: string };
const SB = (p: string): ProviderStatus => ({ adapter: 'sandbox', provider: p, note: 'SANDBOX adapter — no real external calls are made. Not a verified production integration.' });

export interface PushProvider {
  status(): ProviderStatus;
  send(deviceToken: string, notification: { title: string; body: string; data?: Record<string, string> }): Promise<{ id: string; delivered: boolean }>;
}
export interface LlmProvider {
  status(): ProviderStatus;
  complete(input: { system: string; user: string; maxTokens?: number }): Promise<{ text: string; model: string; sandbox: true }>;
}
export interface BillingProvider {
  status(): ProviderStatus;
  offerings(): Promise<{ tier: 'free' | 'pro' | 'elite'; priceUsdMonthly: number }[]>;
  verifyPurchase(userId: string, receipt: string): Promise<{ tier: 'free' | 'pro' | 'elite'; expiresAt: string }>;
}
export interface StorageProvider {
  status(): ProviderStatus;
  put(objectKey: string, bytes: Uint8Array, contentType: string): Promise<{ key: string; size: number }>;
  purgeOwner(prefix: string): Promise<{ objects: number }>;
}
export interface EmailProvider {
  status(): ProviderStatus;
  send(to: string, template: string, vars: Record<string, string>): Promise<{ id: string; accepted: boolean }>;
}

export class SandboxPush implements PushProvider {
  readonly sent: { token: string; title: string }[] = [];
  status() { return SB('fcm/apns'); }
  async send(deviceToken: string, n: { title: string; body: string; data?: Record<string, string> }) {
    if (!deviceToken) throw new Error('deviceToken required');
    this.sent.push({ token: deviceToken, title: n.title });
    return { id: `snd-${randomUUID()}`, delivered: false }; // sandbox never claims real delivery
  }
}
export class SandboxLlm implements LlmProvider {
  status() { return SB('openrouter/openai'); }
  async complete(i: { system: string; user: string; maxTokens?: number }) {
    return { text: `[sandbox] AI response unavailable without provider credentials. Echo of request: ${i.user.slice(0, 80)}`, model: 'sandbox-none', sandbox: true as const };
  }
}
export class SandboxBilling implements BillingProvider {
  status() { return SB('revenuecat/stripe'); }
  async offerings() { return [{ tier: 'free' as const, priceUsdMonthly: 0 }, { tier: 'pro' as const, priceUsdMonthly: 9.99 }, { tier: 'elite' as const, priceUsdMonthly: 19.99 }]; }
  async verifyPurchase() { return { tier: 'free' as const, expiresAt: new Date(0).toISOString() }; }
}
export class SandboxStorage implements StorageProvider {
  private objects = new Map<string, number>();
  status() { return SB('supabase-storage'); }
  async put(k: string, b: Uint8Array) { this.objects.set(k, b.byteLength); return { key: k, size: b.byteLength }; }
  async purgeOwner(prefix: string) { let n = 0; for (const k of [...this.objects.keys()]) if (k.startsWith(prefix)) { this.objects.delete(k); n++; } return { objects: n }; }
}
export class SandboxEmail implements EmailProvider {
  readonly sent: { to: string; template: string }[] = [];
  status() { return SB('transactional-email'); }
  async send(to: string, template: string) {
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(to)) throw new Error('invalid email');
    this.sent.push({ to, template });
    return { id: `snd-${randomUUID()}`, accepted: false };
  }
}

/** F39: wearable sync interfaces. Sandbox until provider OAuth (Health Connect/HealthKit/Garmin) credentials exist. */
export type WearableSample = { kind: 'heart_rate' | 'sleep_hours' | 'hrv_ms' | 'resting_hr'; value: number; at: string; source: string };
export interface WearableProvider {
  status(): ProviderStatus;
  authorize(userId: string): Promise<{ authorized: boolean; reason?: string }>;
  pull(userId: string, since: string): Promise<WearableSample[]>;
}
export class SandboxWearable implements WearableProvider {
  readonly samples: WearableSample[] = [];
  status() { return SB('health-connect/healthkit/garmin'); }
  async authorize(userId: string) { return userId ? { authorized: true } : { authorized: false, reason: 'missing user' }; }
  async pull(_userId: string, since: string) { return this.samples.filter((s) => s.at > since); }
}

/** F32: barcode → product lookup. Open Food Facts is a free, keyless API, so the live
 * adapter is real; photo analysis (F31) remains sandbox until a vision provider key exists. */
export type FoodItem = {
  barcode?: string;
  name: string;
  brand?: string;
  servingG?: number;
  per100g: { kcal?: number; proteinG?: number; carbsG?: number; fatG?: number };
  source: 'openfoodfacts' | 'sandbox';
};
export interface FoodLookupProvider {
  status(): ProviderStatus;
  barcode(code: string): Promise<FoodItem | null>;
  search(query: string): Promise<FoodItem[]>;
}
export interface FoodPhotoProvider {
  status(): ProviderStatus;
  analyze(imageRef: string): Promise<{ items: { name: string; confidence: number }[]; estimateOnly: true; sandbox: true }>;
}

const num = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) ? v : undefined);

export class OpenFoodFactsLookup implements FoodLookupProvider {
  constructor(private readonly base = 'https://world.openfoodfacts.org', private readonly f: typeof fetch = fetch) {}
  status(): ProviderStatus { return { adapter: 'live', provider: 'openfoodfacts', note: 'Free keyless API. Crowd-sourced data — always label attribution and allow user correction.' }; }
  async barcode(code: string): Promise<FoodItem | null> {
    const r = await this.f(`${this.base}/api/v2/product/${encodeURIComponent(code)}.json`, { headers: { 'user-agent': 'RepSenseAI/0.1 (nutrition lookup)' } });
    if (!r.ok) return null;
    const j = (await r.json()) as { status?: number; product?: Record<string, unknown> };
    if (j.status !== 1 || !j.product) return null;
    const p = j.product, n = (p.nutriments ?? {}) as Record<string, unknown>;
    return {
      barcode: code,
      name: String(p.product_name ?? 'Unknown product'),
      brand: typeof p.brands === 'string' ? p.brands : undefined,
      servingG: num(p.serving_quantity),
      per100g: { kcal: num(n['energy-kcal_100g']), proteinG: num(n.proteins_100g), carbsG: num(n.carbohydrates_100g), fatG: num(n.fat_100g) },
      source: 'openfoodfacts',
    };
  }
  async search(query: string): Promise<FoodItem[]> {
    const r = await this.f(`${this.base}/cgi/search.pl?search_terms=${encodeURIComponent(query)}&search_simple=1&action=process&json=1&page_size=10`, { headers: { 'user-agent': 'RepSenseAI/0.1 (nutrition lookup)' } });
    if (!r.ok) return [];
    const j = (await r.json()) as { products?: Record<string, unknown>[] };
    return (j.products ?? []).slice(0, 10).map((p) => {
      const n = (p.nutriments ?? {}) as Record<string, unknown>;
      return {
        barcode: typeof p.code === 'string' ? p.code : undefined,
        name: String(p.product_name ?? 'Unknown product'),
        brand: typeof p.brands === 'string' ? p.brands : undefined,
        servingG: num(p.serving_quantity),
        per100g: { kcal: num(n['energy-kcal_100g']), proteinG: num(n.proteins_100g), carbsG: num(n.carbohydrates_100g), fatG: num(n.fat_100g) },
        source: 'openfoodfacts' as const,
      };
    });
  }
}

export class SandboxFoodPhoto implements FoodPhotoProvider {
  status() { return SB('vision-ai'); }
  async analyze(imageRef: string) {
    if (!imageRef) throw new Error('imageRef required');
    return { items: [] as { name: string; confidence: number }[], estimateOnly: true as const, sandbox: true as const };
  }
}

/** F02: realtime voice coach session. Server mints an ephemeral session token so the
 * provider key never reaches the client; the client opens a realtime channel itself.
 * Sandbox until OpenAI/OpenRouter realtime credentials land in orchestrator/blockers.json. */
export interface VoiceSessionProvider {
  status(): ProviderStatus;
  createSession(input: { userId: string; entitlement: 'free' | 'pro' | 'elite'; workoutContext?: Record<string, unknown> }): Promise<{
    sessionId: string;
    clientToken: string | null;  // null in sandbox — no real session can be created
    expiresAt: string;
    model: string;
    sandbox: boolean;
  }>;
}
export class SandboxVoiceSession implements VoiceSessionProvider {
  readonly created: string[] = [];
  status() { return SB('openai-realtime'); }
  async createSession(i: { userId: string; entitlement: 'free' | 'pro' | 'elite' }) {
    if (i.entitlement === 'free') throw new Error('voice coach requires pro or elite entitlement');
    this.created.push(i.userId);
    return { sessionId: `snd-${randomUUID()}`, clientToken: null, expiresAt: new Date(Date.now() + 10 * 60e3).toISOString(), model: 'sandbox-none', sandbox: true };
  }
}

/** F15: equipment image classification. Sandbox until a vision model key lands;
 * a sandbox classifier NEVER returns detections it can't prove. */
export interface EquipmentClassifier {
  status(): ProviderStatus;
  classify(imageRef: string): Promise<{ candidates: { label: string; confidence: number }[]; sandbox: boolean }>;
}
export class SandboxEquipmentClassifier implements EquipmentClassifier {
  status() { return SB('vision-equipment'); }
  async classify(imageRef: string) {
    if (!imageRef) throw new Error('imageRef required');
    return { candidates: [] as { label: string; confidence: number }[], sandbox: true };
  }
}

/** Error/crash reporting. Sandbox until a Sentry DSN lands (blockers.json B06+);
 * the adapter buffers events for inspection but never claims delivery. */
export interface ErrorReporter {
  status(): ProviderStatus;
  capture(error: Error, context?: Record<string, unknown>): Promise<{ eventId: string; delivered: boolean }>;
  flush(): Promise<number>;
}
export class SandboxErrorReporter implements ErrorReporter {
  readonly events: { message: string; context?: Record<string, unknown> }[] = [];
  status() { return SB('sentry'); }
  async capture(error: Error, context?: Record<string, unknown>) {
    this.events.push({ message: error.message, context });
    return { eventId: `snd-${randomUUID()}`, delivered: false };
  }
  async flush() { return this.events.length; }
}
