import { HttpError } from './errors.js';

/** Fixed-window limiter keyed on any identity (IP or user id). In-memory per instance;
 *  swap for a shared store if the API ever runs multi-replica. */
export function rateLimiter({ windowMs = 60_000, max = 300 }: { windowMs?: number; max?: number }) {
  const buckets = new Map<string, { reset: number; n: number }>();
  const sweeper = setInterval(() => {
    const now = Date.now();
    for (const [k, b] of buckets) if (b.reset < now) buckets.delete(k);
  }, windowMs * 2);
  sweeper.unref();
  return function hit(key: string): { limited: boolean; retryAfter: number } {
    const now = Date.now();
    let b = buckets.get(key);
    if (!b || b.reset <= now) { b = { reset: now + windowMs, n: 0 }; buckets.set(key, b); }
    b.n++;
    const retryAfter = Math.max(0, Math.ceil((b.reset - now) / 1000));
    if (b.n > max) throw new HttpError(429, 'rate_limited', 'Too many requests', [], { retry_after: retryAfter });
    return { limited: false, retryAfter };
  };
}
