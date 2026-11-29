import type { Pool } from 'pg';
import type { PushProvider } from '@repsense/providers';
import type { Consumer } from './outbox.js';

/**
 * F44 dispatcher: picks up pending scheduled_notifications whose send_at has arrived,
 * re-checks the owner's stored preferences (they may have changed after scheduling),
 * skips quiet hours evaluated in the owner's timezone, then pushes to every active
 * device token. Each row is marked atomically in its own transaction together with
 * its notification_sends log rows and the notification.sent outbox event.
 */

type DueRow = {
  id: string;
  owner_id: string;
  category: string;
  title: string;
  body: string;
  data: Record<string, string>;
  send_at: string;
};

export type DispatchResult = { sent: number; failed: number; skipped_pref: number; skipped_quiet: number };
type Prefs = { categories?: Record<string, boolean>; quiet_hours?: { start: string; end: string } | null; timezone?: string; push_enabled?: boolean };

/** Quiet window "HH:MM".."HH:MM" in the owner's stored timezone; windows may cross midnight. */
export function inQuietHours(quiet: { start: string; end: string } | null | undefined, tz: string | undefined, now: Date): boolean {
  if (!quiet?.start || !quiet?.end) return false;
  const fmt = (zone: string) => new Intl.DateTimeFormat('en-GB', { timeZone: zone, hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(now);
  let hm: string;
  try {
    hm = fmt(tz || 'UTC');
  } catch {
    hm = fmt('UTC'); // invalid stored timezone: never crash dispatch, fall back honestly
  }
  const [h = 0, m = 0] = hm.split(':').map(Number);
  const t = h * 60 + m;
  const [sh = 0, sm = 0] = String(quiet.start).split(':').map(Number);
  const [eh = 0, em = 0] = String(quiet.end).split(':').map(Number);
  const s = sh * 60 + sm;
  const e = eh * 60 + em;
  if (s === e) return false;
  return s < e ? t >= s && t < e : t >= s || t < e;
}

export async function dispatchDue(
  pool: Pool,
  push: PushProvider,
  opts: { batch?: number; now?: Date; log?: (msg: string, extra?: object) => void } = {},
): Promise<DispatchResult> {
  const { batch = 50, now = new Date(), log = () => undefined } = opts;
  const out: DispatchResult = { sent: 0, failed: 0, skipped_pref: 0, skipped_quiet: 0 };
  const due = await pool.query<{ id: string }>(
    `select id from public.scheduled_notifications where status = 'pending' and send_at <= $1 order by send_at limit $2`,
    [now, batch],
  );

  for (const { id } of due.rows) {
    const c = await pool.connect();
    try {
      await c.query('begin');
      // Claim atomically: lock the row while still pending; a committed status change
      // by another worker makes this match zero rows.
      const { rows: [n] } = await c.query<DueRow>(
        `select * from public.scheduled_notifications where id = $1 and status = 'pending' for update`,
        [id],
      );
      if (!n) {
        await c.query('rollback');
        continue;
      }

      const pref = (await c.query<Prefs>('select categories, quiet_hours, timezone, push_enabled from public.notification_preferences where owner_id = $1', [n.owner_id])).rows[0];
      const catOn = pref?.categories?.[n.category] ?? true;
      const pushOn = pref?.push_enabled ?? true;

      let status: 'sent' | 'failed' | 'skipped_pref' | 'skipped_quiet';
      if (!catOn || !pushOn) {
        status = 'skipped_pref';
      } else if (inQuietHours(pref?.quiet_hours, pref?.timezone, now)) {
        status = 'skipped_quiet';
      } else {
        const devices = (await c.query<{ token: string }>(
          'select token from public.device_tokens where owner_id = $1 and revoked_at is null order by registered_at',
          [n.owner_id],
        )).rows.map((r) => r.token);
        status = 'sent';
        if (devices.length === 0) status = 'failed'; // nothing active to deliver to
        const provider = push.status().provider;
        for (const token of devices) {
          try {
            const res = await push.send(token, { title: n.title, body: n.body, data: n.data });
            await c.query(
              'insert into public.notification_sends (owner_id, scheduled_id, provider, provider_id, outcome) values ($1,$2,$3,$4,$5)',
              [n.owner_id, n.id, provider, res.id, res.delivered ? 'delivered' : 'sent'],
            );
          } catch (e) {
            status = 'failed';
            await c.query(
              "insert into public.notification_sends (owner_id, scheduled_id, provider, provider_id, outcome) values ($1,$2,$3,null,'failed')",
              [n.owner_id, n.id, provider],
            );
            log('push send failed', { scheduled_id: n.id, error: (e as Error).name });
          }
        }
        if (status === 'sent') {
          await c.query(
            `insert into public.outbox_events (event_type, aggregate_id, aggregate_version, payload)
             values ('notification.sent', $1, 1, $2)`,
            [n.id, JSON.stringify({ owner_id: n.owner_id, category: n.category, devices: devices.length })],
          );
        }
      }

      await c.query('update public.scheduled_notifications set status = $2 where id = $1', [n.id, status]);
      await c.query('commit');
      out[status] += 1;
    } catch (e) {
      await c.query('rollback').catch(() => undefined);
      log('dispatch failed', { scheduled_id: id, error: (e as Error).name });
      out.failed += 1;
    } finally {
      c.release();
    }
  }
  return out;
}

/**
 * notifications.dispatcher consumer for the outbox runOnce loop. 'notification.due' is the
 * claimed event type; the time-based pickup itself runs from the main-loop tick via
 * dispatchDue (scheduled_notifications is not outbox-fed), and this consumer lets any
 * emitted notification.due event trigger an extra pass. Effectively-once: redelivery is
 * harmless because dispatchDue only touches rows still pending.
 */
export const notificationConsumers = (pool: Pool, push: PushProvider): Consumer[] => [
  {
    name: 'notifications.dispatcher',
    eventType: 'notification.due',
    handle: async () => {
      await dispatchDue(pool, push);
    },
  },
];
