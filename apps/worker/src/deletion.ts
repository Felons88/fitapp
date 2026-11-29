import type { PoolClient } from 'pg';
import type { Consumer } from './outbox.js';

/** Removes private objects (originals, derivatives) for an owner. Real storage purging plugs in here. */
export interface StoragePurger {
  purgeOwner(ownerId: string): Promise<{ objects: number; note?: string }>;
}

/** No media is stored yet (F25/F28 not built); reports zero objects honestly. */
export const noMediaYet: StoragePurger = { purgeOwner: async () => ({ objects: 0, note: 'no media storage implemented yet' }) };

// Explicit, ordered enumeration so deletion evidence lists every store touched (security/07-retention).
const STEPS: { name: string; sql: string }[] = [
  { name: 'rep_events', sql: 'delete from public.rep_events where owner_id = $1' },
  { name: 'workout_sets', sql: 'delete from public.workout_sets where owner_id = $1' },
  { name: 'workout_sessions', sql: 'delete from public.workout_sessions where owner_id = $1' },
  { name: 'usage_ledger', sql: 'delete from public.usage_ledger where owner_id = $1' },
  { name: 'idempotency_keys', sql: 'delete from public.idempotency_keys where owner_id = $1' },
  { name: 'consent_events', sql: 'delete from public.consent_events where owner_id = $1' },
  { name: 'entitlements', sql: 'delete from public.entitlements where owner_id = $1' },
  { name: 'profiles', sql: 'delete from public.profiles where owner_id = $1' },
  { name: 'auth_user', sql: 'delete from auth.users where id = $1' },
];

export function deletionConsumer(storage: StoragePurger = noMediaYet): Consumer {
  return {
    name: 'privacy.deletion',
    eventType: 'privacy.deletion_requested',
    async handle(ev, c: PoolClient) {
      const ownerId = String(ev.payload.owner_id);
      await c.query("update public.deletion_requests set status = 'processing' where id = $1", [ev.aggregate_id]);
      const steps: { step: string; rows: number; note?: string }[] = [];
      const media = await storage.purgeOwner(ownerId);
      steps.push({ step: 'storage', rows: media.objects, note: media.note });
      for (const s of STEPS) {
        const r = await c.query(s.sql, [ownerId]);
        steps.push({ step: s.name, rows: r.rowCount ?? 0 });
      }
      await c.query("update public.deletion_requests set status = 'completed', completed_at = now(), steps = $2 where id = $1", [ev.aggregate_id, JSON.stringify(steps)]);
      await c.query('insert into public.audit_log (actor_id, action, target, detail) values (null, $1, $2, $3)', ['privacy.deletion_completed', ev.aggregate_id, JSON.stringify({ steps: steps.length })]);
    },
  };
}
