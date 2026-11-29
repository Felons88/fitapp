import { execSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import pg from 'pg';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { SandboxPush, type PushProvider } from '@repsense/providers';
import { dispatchDue, inQuietHours, notificationConsumers } from '../src/notifications.js';
import { runOnce } from '../src/outbox.js';

const status = JSON.parse(execSync('supabase status -o json', { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }));
const pool = new pg.Pool({ connectionString: status.DB_URL });
const admin = { apikey: status.SECRET_KEY as string, authorization: `Bearer ${status.SERVICE_ROLE_KEY}`, 'content-type': 'application/json' };
async function user() {
  const r = await fetch(`${status.API_URL}/auth/v1/admin/users`, { method: 'POST', headers: admin, body: JSON.stringify({ email: `n${randomUUID()}@t.local`, password: randomUUID(), email_confirm: true }) });
  return ((await r.json()) as { id: string }).id;
}

/** Injectable push mock: records tokens; optionally fails. */
const makePush = (fail = false): PushProvider & { sent: string[] } => {
  const sent: string[] = [];
  return {
    sent,
    status: () => ({ adapter: 'sandbox', provider: 'test-push', note: 'mock adapter' }),
    send: async (token: string) => {
      if (fail) throw new Error('push gateway down');
      sent.push(token);
      return { id: `mock-${sent.length}`, delivered: true };
    },
  };
};

const ALL_ON = {
  workout_reminders: true, recovery_reminders: true, hydration_reminders: true, weekly_report: true,
  prs: true, achievements: true, challenge_updates: true, friend_activity: true, security: true,
};
const schedule = (owner: string, category: string, over: { send_at?: Date; dedupe?: string | null } = {}) =>
  pool.query('select * from public.schedule_notification($1,$2,$3,$4,$5,$6::jsonb,$7)',
    [owner, category, over.send_at ?? new Date(Date.now() - 60_000), 'Hi', 'Body', '{}', over.dedupe ?? null]).then((r) => r.rows[0]);
const insertPending = (owner: string, category: string, dedupe: string | null = null) =>
  pool.query("insert into public.scheduled_notifications (owner_id, category, send_at, title, body, status, dedupe_key) values ($1,$2,$3,'t','b','pending',$4) returning *",
    [owner, category, new Date(Date.now() - 60_000), dedupe]).then((r) => r.rows[0]);
const state = (id: string) => pool.query('select status from public.scheduled_notifications where id = $1', [id]).then((r) => r.rows[0]?.status);
const sends = (id: string) => pool.query('select provider_id, outcome from public.notification_sends where scheduled_id = $1 order by sent_at', [id]).then((r) => r.rows);
const addDevice = (owner: string, token: string, revoked = false) =>
  pool.query('insert into public.device_tokens (owner_id, platform, token, revoked_at) values ($1,$2,$3,$4)', [owner, 'fcm', token, revoked ? new Date() : null]);
const setPrefs = (owner: string, prefs: { categories?: object; quiet_hours?: object | null; timezone?: string; push_enabled?: boolean }) =>
  pool.query('insert into public.notification_preferences (owner_id, categories, quiet_hours, timezone, push_enabled) values ($1,$2,$3,$4,$5)',
    [owner, JSON.stringify(prefs.categories ?? ALL_ON), prefs.quiet_hours === undefined ? null : JSON.stringify(prefs.quiet_hours), prefs.timezone ?? 'UTC', prefs.push_enabled ?? true]);

beforeAll(async () => {
  // other suites may have left pending rows + devices behind; retire them so only
  // rows created in this file can be dispatched by these tests
  await pool.query("update public.scheduled_notifications set status = 'skipped_quiet' where status = 'pending'");
});
afterAll(() => pool.end());

describe('F44 notification dispatch (worker tick)', () => {
  it('dispatches a due notification to all active device tokens, logs sends, emits notification.sent', async () => {
    const u = await user();
    await addDevice(u, 'dev-1');
    await addDevice(u, 'dev-2');
    await addDevice(u, 'dev-old', true); // revoked: must not be sent
    const n = await schedule(u, 'workout_reminders');

    const push = makePush();
    const r = await dispatchDue(pool, push);
    expect(r.sent).toBeGreaterThanOrEqual(1);
    const mine = push.sent.filter((t) => ['dev-1', 'dev-2', 'dev-old'].includes(t));
    expect(mine.sort()).toEqual(['dev-1', 'dev-2']); // revoked token never receives a push
    expect(await state(n.id)).toBe('sent');

    const log = await sends(n.id);
    expect(log).toHaveLength(2);
    expect(log.every((s) => s.provider_id?.startsWith('mock-') && s.outcome === 'delivered')).toBe(true);
    const ev = await pool.query("select * from public.outbox_events where event_type = 'notification.sent' and aggregate_id = $1", [n.id]);
    expect(ev.rows).toHaveLength(1);
    expect(ev.rows[0].payload).toMatchObject({ owner_id: u, devices: 2 });

    // idempotent tick: a second pass touches nothing already dispatched
    const push2 = makePush();
    await dispatchDue(pool, push2);
    expect(push2.sent.filter((t) => ['dev-1', 'dev-2', 'dev-old'].includes(t))).toHaveLength(0);
    expect((await sends(n.id))).toHaveLength(2);
  });

  it('marks skipped_quiet when send_at lands inside the stored quiet hours', async () => {
    const u = await user();
    await addDevice(u, 'dev-q');
    // quiet window of ~5h around the current UTC hour, valid whenever the test runs
    const pad = (x: number) => String(x).padStart(2, '0');
    const nowH = new Date().getUTCHours();
    await setPrefs(u, { quiet_hours: { start: `${pad((nowH + 22) % 24)}:00`, end: `${pad((nowH + 2) % 24)}:59` }, timezone: 'UTC' });
    const n = await insertPending(u, 'workout_reminders');

    const push = makePush();
    await dispatchDue(pool, push);
    expect(await state(n.id)).toBe('skipped_quiet');
    expect(push.sent).not.toContain('dev-q');
    expect(await sends(n.id)).toHaveLength(0);
  });

  it('marks skipped_pref when the category was disabled after scheduling, and schedule_notification pre-skips too', async () => {
    const u = await user();
    await addDevice(u, 'dev-p');
    await setPrefs(u, { categories: { ...ALL_ON, prs: false } });

    // category disabled BEFORE scheduling -> function stores skipped_pref immediately
    const pre = await schedule(u, 'prs');
    expect(pre.status).toBe('skipped_pref');

    // category disabled AFTER a pending row exists -> dispatcher flips it to skipped_pref
    const n = await insertPending(u, 'prs');
    const push = makePush();
    await dispatchDue(pool, push);
    expect(await state(n.id)).toBe('skipped_pref');
    expect(push.sent).not.toContain('dev-p');
  });

  it('push_enabled=false skips even when all categories are on', async () => {
    const u = await user();
    await addDevice(u, 'dev-off');
    await setPrefs(u, { push_enabled: false });
    const n = await insertPending(u, 'security');
    await dispatchDue(pool, makePush());
    expect(await state(n.id)).toBe('skipped_pref');
  });

  it('marks failed when the push provider throws and logs the failed send', async () => {
    const u = await user();
    await addDevice(u, 'dev-f');
    const n = await insertPending(u, 'security');
    const r = await dispatchDue(pool, makePush(true));
    expect(r.failed).toBeGreaterThanOrEqual(1);
    expect(await state(n.id)).toBe('failed');
    const log = await sends(n.id);
    expect(log).toHaveLength(1);
    expect(log[0].outcome).toBe('failed');
    expect((await pool.query("select count(*)::int c from public.outbox_events where event_type = 'notification.sent' and aggregate_id = $1", [n.id])).rows[0].c).toBe(0);
  });

  it('dedupe_key makes repeated scheduling a no-op per owner', async () => {
    const u = await user();
    const a = await schedule(u, 'weekly_report', { dedupe: 'wr-2026-49' });
    const b = await schedule(u, 'weekly_report', { dedupe: 'wr-2026-49' });
    expect(b.id).toBe(a.id);
    expect((await pool.query('select count(*)::int n from public.scheduled_notifications where owner_id = $1 and dedupe_key = $2', [u, 'wr-2026-49'])).rows[0].n).toBe(1);
    // different key for a different week creates a new row
    const c = await schedule(u, 'weekly_report', { dedupe: 'wr-2026-50' });
    expect(c.id).not.toBe(a.id);
  });

  it('notifications.dispatcher consumer is registered for notification.due and is redelivery-safe', async () => {
    const push = makePush();
    const consumers = notificationConsumers(pool, push);
    expect(consumers[0]).toMatchObject({ name: 'notifications.dispatcher', eventType: 'notification.due' });
    const id = randomUUID();
    await pool.query("insert into public.outbox_events (event_id, event_type, aggregate_id, aggregate_version, payload) values ($1,'notification.due',$2,1,'{}')", [id, randomUUID()]);
    const r = await runOnce(pool, consumers);
    expect(r.processed).toBe(1);
    expect(r.deadLettered).toBe(0);
  });

  it('quiet-hours math handles midnight-crossing windows and bad timezones', () => {
    const at = (h: number, m = 0) => new Date(Date.UTC(2026, 0, 15, h, m));
    expect(inQuietHours({ start: '22:00', end: '07:00' }, 'UTC', at(23))).toBe(true);
    expect(inQuietHours({ start: '22:00', end: '07:00' }, 'UTC', at(6, 59))).toBe(true);
    expect(inQuietHours({ start: '22:00', end: '07:00' }, 'UTC', at(12))).toBe(false);
    expect(inQuietHours(null, 'UTC', at(2))).toBe(false);
    expect(inQuietHours({ start: '00:00', end: '23:59' }, 'Bogus/Zone', at(12))).toBe(true); // falls back to UTC, never throws
  });

  it('the shipped adapter is honestly labeled sandbox, never production', () => {
    expect(new SandboxPush().status().adapter).toBe('sandbox');
    expect(new SandboxPush().status().note).toMatch(/SANDBOX/);
  });
});
