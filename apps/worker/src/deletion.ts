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
  { name: 'food_entries', sql: 'delete from public.food_entries where owner_id = $1' },
  { name: 'water_entries', sql: 'delete from public.water_entries where owner_id = $1' },
  { name: 'recovery_checkins', sql: 'delete from public.recovery_checkins where owner_id = $1' },
  { name: 'nutrition_targets', sql: 'delete from public.nutrition_targets where owner_id = $1' },
  { name: 'body_measurements', sql: 'delete from public.body_measurements where owner_id = $1' },
  { name: 'progress_photos', sql: 'delete from public.progress_photos where owner_id = $1' },
  { name: 'coach_memory', sql: 'delete from public.coach_memory where owner_id = $1' },
  { name: 'weekly_reports', sql: 'delete from public.weekly_reports where owner_id = $1' },
  { name: 'scheduled_sessions', sql: 'delete from public.scheduled_sessions where owner_id = $1' },
  { name: 'scheduled_notifications', sql: 'delete from public.scheduled_notifications where owner_id = $1' },
  { name: 'notification_sends', sql: 'delete from public.notification_sends where owner_id = $1' },
  { name: 'notification_preferences', sql: 'delete from public.notification_preferences where owner_id = $1' },
  { name: 'device_tokens', sql: 'delete from public.device_tokens where owner_id = $1' },
  { name: 'user_achievements', sql: 'delete from public.user_achievements where owner_id = $1' },
  { name: 'friendship_pairs', sql: 'delete from public.friendship_pairs where owner_id = $1 or friend_id = $1' },
  { name: 'profile_visibility', sql: 'delete from public.profile_visibility where owner_id = $1' },
  { name: 'challenge_members', sql: 'delete from public.challenge_members where owner_id = $1' },
  { name: 'challenges', sql: 'delete from public.challenges where owner_id = $1' },
  { name: 'trainer_clients', sql: 'delete from public.trainer_clients where trainer_id = $1 or client_id = $1' },
  { name: 'user_roles', sql: 'delete from public.user_roles where user_id = $1' },
  { name: 'plan_exercise_substitutions', sql: 'delete from public.plan_exercise_substitutions where owner_id = $1' },
  { name: 'plan_exercises', sql: 'delete from public.plan_exercises where owner_id = $1' },
  { name: 'plan_days', sql: 'delete from public.plan_days where owner_id = $1' },
  { name: 'plans', sql: 'delete from public.plans where owner_id = $1' },
  { name: 'routine_exercises', sql: 'delete from public.routine_exercises where owner_id = $1' },
  { name: 'routines', sql: 'delete from public.routines where owner_id = $1' },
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
