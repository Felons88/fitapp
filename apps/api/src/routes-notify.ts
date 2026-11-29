import { z } from 'zod';
import type { FastifyRequest } from 'fastify';
import { IfMatchHeader, NotificationPreferencesPut, RegisterDevice, TestNotification } from '@repsense/contracts';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

const iso = (d: Date | string | null) => (d === null || d === undefined ? null : new Date(d).toISOString());
type Row = Record<string, any>;

const DEFAULT_CATEGORIES = {
  workout_reminders: true, recovery_reminders: true, hydration_reminders: true, weekly_report: true,
  prs: true, achievements: true, challenge_updates: true, friend_activity: true, security: true,
};

const prefOut = (r?: Row) => ({
  categories: r?.categories ?? DEFAULT_CATEGORIES,
  quiet_hours: r?.quiet_hours ?? null,
  timezone: r?.timezone ?? 'UTC',
  push_enabled: r?.push_enabled ?? true,
  version: r?.version ?? 0,
});
const devOut = (r: Row) => ({
  id: r.id, owner_id: r.owner_id, platform: r.platform, token: r.token,
  registered_at: iso(r.registered_at), revoked_at: iso(r.revoked_at), version: r.version,
});
const schedOut = (r: Row) => ({
  id: r.id, owner_id: r.owner_id, category: r.category, send_at: iso(r.send_at), title: r.title,
  body: r.body, data: r.data, status: r.status, dedupe_key: r.dedupe_key ?? null, version: r.version,
});
const sendOut = (r: Row) => ({
  id: r.id, scheduled_id: r.scheduled_id ?? null, provider: r.provider, provider_id: r.provider_id ?? null,
  sent_at: iso(r.sent_at), outcome: r.outcome,
});

export function registerNotifyRoutes({ app, pool, authenticate, mutate, wrap, parse }: Ctx) {
  // ---------- F44 smart notifications ----------

  const version = (req: FastifyRequest) => Number(parse(IfMatchHeader, req.headers['if-match']).slice(1, -1));

  // Effective preferences; defaults (all enabled, UTC, no quiet hours) when unset.
  app.get('/v1/notifications/preferences', async (req) => {
    const userId = await authenticate(req);
    const row = await withUser(pool, userId, (c) =>
      c.query('select * from public.notification_preferences where owner_id = $1', [userId]).then((r) => r.rows[0] as Row | undefined));
    return wrap(req, prefOut(row), row?.version ?? 0);
  });

  // Full replace of the prefs object, optimistic-concurrency via If-Match.
  // If-Match "0" creates the row (version 1); a stale version returns 409 + current.
  app.put('/v1/notifications/preferences', async (req, reply) => {
    const b = parse(NotificationPreferencesPut, req.body);
    const expected = version(req);
    try {
      new Intl.DateTimeFormat('en', { timeZone: b.timezone });
    } catch {
      throw new HttpError(422, 'validation_failed', 'Invalid request', [{ field: 'timezone', message: 'unknown IANA timezone' }]);
    }
    const out = await mutate(req, async (c, userId) => {
      const cur = (await c.query('select * from public.notification_preferences where owner_id = $1', [userId])).rows[0] as Row | undefined;
      const vals = [JSON.stringify(b.categories), b.quiet_hours === null ? null : JSON.stringify(b.quiet_hours), b.timezone, b.push_enabled];
      if (!cur) {
        if (expected !== 0) throw new HttpError(409, 'conflict', 'Stale version', [], { current: prefOut() });
        const { rows } = await c.query(
          'insert into public.notification_preferences (owner_id, categories, quiet_hours, timezone, push_enabled) values ($1,$2,$3,$4,$5) returning *',
          [userId, ...vals],
        );
        return { status: 200, body: wrap(req, prefOut(rows[0]), rows[0].version) };
      }
      if (cur.version !== expected) throw new HttpError(409, 'conflict', 'Stale version', [], { current: prefOut(cur) });
      const { rows } = await c.query(
        'update public.notification_preferences set categories = $2, quiet_hours = $3, timezone = $4, push_enabled = $5 where owner_id = $1 returning *',
        [userId, ...vals],
      );
      return { status: 200, body: wrap(req, prefOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  // Idempotent device registration; re-registering reactivates a revoked token.
  app.post('/v1/notifications/devices', async (req, reply) => {
    const b = parse(RegisterDevice, req.body);
    const out = await mutate(req, async (c, userId) => {
      const prior = (await c.query('select id from public.device_tokens where owner_id = $1 and token = $2', [userId, b.token])).rows[0];
      const { rows } = await c.query(
        `insert into public.device_tokens (owner_id, platform, token) values ($1,$2,$3)
         on conflict (owner_id, token) do update set platform = excluded.platform, revoked_at = null
         returning *`,
        [userId, b.platform, b.token],
      );
      return { status: prior ? 200 : 201, body: wrap(req, devOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  // Soft revoke; deleting an already-revoked or missing token is still honest (404 only when unknown).
  app.delete('/v1/notifications/devices/:token', async (req, reply) => {
    const { token } = parse(z.object({ token: z.string().min(1).max(512) }), req.params);
    const out = await mutate(req, async (c, userId) => {
      const { rows } = await c.query(
        'update public.device_tokens set revoked_at = now() where owner_id = $1 and token = $2 and revoked_at is null returning *',
        [userId, token],
      );
      if (rows[0]) return { status: 200, body: wrap(req, devOut(rows[0]), rows[0].version) };
      const cur = (await c.query('select * from public.device_tokens where owner_id = $1 and token = $2', [userId, token])).rows[0] as Row | undefined;
      if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
      return { status: 200, body: wrap(req, devOut(cur), cur.version) };
    });
    return reply.status(out.status).send(out.body);
  });

  // Recent scheduled notifications and their send log (owner-scoped by RLS).
  app.get('/v1/notifications', async (req) => {
    const userId = await authenticate(req);
    const out = await withUser(pool, userId, async (c) => ({
      scheduled: (await c.query('select * from public.scheduled_notifications order by send_at desc limit 50')).rows as Row[],
      sends: (await c.query('select * from public.notification_sends order by sent_at desc limit 50')).rows as Row[],
    }));
    return wrap(req, { scheduled: out.scheduled.map(schedOut), sends: out.sends.map(sendOut) }, 0);
  });

  // Schedules a test notification due immediately (send_at = now()); the existing
  // per-user/per-IP rate limiter keeps this from being abused. Honors the stored
  // category preference: a disabled category stores a skipped_pref row instead.
  app.post('/v1/notifications/test', async (req, reply) => {
    const b = parse(TestNotification, req.body);
    const out = await mutate(req, async (c, userId) => {
      const { rows } = await c.query(
        'select * from public.schedule_notification($1,$2,now(),$3,$4,$5::jsonb,$6)',
        [userId, b.category, 'RepSense test notification', `Test ${b.category} notification`, JSON.stringify({ deep_link: '/notifications' }), null],
      );
      return { status: 201, body: wrap(req, schedOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });
}
