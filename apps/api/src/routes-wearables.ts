import type { Ctx } from './routes-extra.js';
import type { WearableProvider } from '@repsense/providers';

// F39: wearable sync interfaces. Provider OAuth for Health Connect / HealthKit /
// Garmin is blocked on credentials (blockers.json) — the sandbox adapter is honest
// about it: it reports adapter:'sandbox' and returns zero samples.
export function registerWearableRoutes(ctx: Ctx, wearable?: WearableProvider): void {
  const { app, authenticate, wrap } = ctx;

  app.get('/v1/wearables/providers', async (req) => {
    await authenticate(req);
    const status = wearable?.status() ?? { adapter: 'sandbox' as const, provider: 'none', note: 'No wearable provider configured — Health Connect/HealthKit/Garmin OAuth is blocked on credentials.' };
    return wrap(req, { providers: [{ id: status.provider, status }] }, 0);
  });

  app.post('/v1/wearables/sync', async (req, reply) => {
    const userId = await authenticate(req);
    if (!wearable) return reply.status(503).send({ error: { code: 'provider_unavailable', message: 'No wearable provider configured.' } });
    const since = ((req.body as { since?: string } | null)?.since ?? new Date(Date.now() - 30 * 86400e3).toISOString());
    const auth = await wearable.authorize(userId);
    if (!auth.authorized) return reply.status(503).send({ error: { code: 'provider_unavailable', message: auth.reason ?? 'Wearable authorization unavailable (sandbox).' } });
    const samples = await wearable.pull(userId, since);
    const status = wearable.status();
    return wrap(req, { synced: samples.length, samples, adapter: status.adapter, note: status.note }, 0);
  });
}
