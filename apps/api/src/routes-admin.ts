import { z } from 'zod';
import type { PoolClient } from 'pg';
import { AdminAuditQuery, AdminRoleUpdate, AdminUsersQuery, TrainerClientInvite, TrainerLinkAction } from '@repsense/contracts';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

const Params = z.object({ id: z.string().uuid() });
const iso = (d: Date | string | null) => (d === null ? null : new Date(d).toISOString());
type Row = Record<string, any>;

const linkOut = (r: Row) => ({
  id: r.id, trainer_id: r.trainer_id, client_id: r.client_id, status: r.status,
  share_details: r.share_details, created_at: iso(r.created_at), version: r.version,
});

const REAUTH_WINDOW_SECONDS = 15 * 60;

export function registerAdminRoutes({ app, pool, authenticate, recentAuthAgeSeconds, mutate, wrap, idemKey, parse }: Ctx) {
  // Roles come from the user_roles table via has_role() (SECURITY DEFINER). The JWT
  // proves identity only — a caller cannot elevate itself via a header or a body key
  // (payload schemas are strict, so injected role keys are rejected with 422).
  const requireRole = async (c: PoolClient, role: string) => {
    const ok = (await c.query('select public.has_role(auth.uid(), $1) as ok', [role])).rows[0]?.ok === true;
    if (!ok) throw new HttpError(403, 'forbidden', 'Not permitted');
  };

  // ---------- F49 personal trainer portal ----------

  // Trainer invites a client by user id; the link stays pending until the client accepts.
  app.post('/v1/trainer/clients/invite', async (req, reply) => {
    const b = parse(TrainerClientInvite, req.body);
    const out = await mutate(req, async (c, userId) => {
      await requireRole(c, 'trainer');
      if (b.client_id === userId) throw new HttpError(422, 'validation_failed', 'Invalid request', [{ field: 'client_id', message: 'cannot link yourself' }]);
      const dup = await c.query(
        `select id from public.trainer_clients where trainer_id = $1 and client_id = $2 and status in ('pending','active')`,
        [userId, b.client_id],
      );
      if (dup.rows[0]) throw new HttpError(409, 'conflict', 'Trainer link already exists');
      const { rows } = await c.query(
        `insert into public.trainer_clients (id, trainer_id, client_id, status, client_operation_id)
         values ($1,$2,$3,'pending',$4) returning *`,
        [b.id, userId, b.client_id, idemKey(req)],
      );
      return { status: 201, body: wrap(req, linkOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  // The invited client accepts a pending link (and may grant share_details consent).
  app.post('/v1/trainer/clients/:id/accept', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const b = parse(TrainerLinkAction, req.body ?? {});
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query(
        `update public.trainer_clients set status = 'active', share_details = coalesce($2, share_details)
          where id = $1 and client_id = auth.uid() and status = 'pending' returning *`,
        [id, b.share_details ?? null],
      );
      if (!rows[0]) {
        const cur = (await c.query('select * from public.trainer_clients where id = $1', [id])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        throw new HttpError(409, 'conflict', 'Link is not a pending invite for you', [], { current: linkOut(cur) });
      }
      return { status: 200, body: wrap(req, linkOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  // Either party ends (or declines/cancels) a link; RLS limits the update to the parties.
  app.post('/v1/trainer/clients/:id/end', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query(
        `update public.trainer_clients set status = 'ended' where id = $1 and status in ('pending','active') returning *`,
        [id],
      );
      if (!rows[0]) {
        const cur = (await c.query('select * from public.trainer_clients where id = $1', [id])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        throw new HttpError(409, 'conflict', 'Link is not live', [], { current: linkOut(cur) });
      }
      return { status: 200, body: wrap(req, linkOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/trainer/clients', async (req) => {
    const userId = await authenticate(req);
    const rows = await withUser(pool, userId, async (c) => {
      await requireRole(c, 'trainer');
      return (await c.query('select * from public.trainer_clients where trainer_id = auth.uid() order by created_at')).rows as Row[];
    });
    return wrap(req, rows.map(linkOut), 0);
  });

  // Aggregate client summary for the linked trainer. Enforced inside the RPC:
  // active link required; counts only unless the client enabled share_details;
  // progress_photos and body_measurements are never part of the projection.
  app.get('/v1/trainer/clients/:id/summary', async (req) => {
    const userId = await authenticate(req);
    const { id } = parse(Params, req.params);
    const { rows } = await withUser(pool, userId, (c) => c.query('select public.trainer_client_summary($1) as s', [id]));
    return wrap(req, rows[0].s, 0);
  });

  // Client-facing view of their trainer links (pending invites / active / ended).
  app.get('/v1/me/trainer', async (req) => {
    const userId = await authenticate(req);
    const rows = await withUser(pool, userId, (c) =>
      c.query('select * from public.trainer_clients where client_id = auth.uid() order by created_at').then((r) => r.rows as Row[]),
    );
    const links = rows.map(linkOut);
    return wrap(req, {
      incoming: links.filter((l) => l.status === 'pending'),
      active: links.filter((l) => l.status === 'active'),
      ended: links.filter((l) => l.status === 'ended'),
    }, 0);
  });

  // Resolves the caller's actionable link: explicit link_id, or the single link in
  // one of the given states; ambiguous state requires an explicit link_id.
  const resolveMyLink = async (c: PoolClient, linkId: string | undefined, statuses: string[]): Promise<Row> => {
    if (linkId) {
      const r = (await c.query('select * from public.trainer_clients where id = $1 and client_id = auth.uid() and status = any($2::text[])', [linkId, statuses])).rows[0];
      if (!r) {
        const cur = (await c.query('select * from public.trainer_clients where id = $1 and client_id = auth.uid()', [linkId])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        throw new HttpError(409, 'conflict', 'Link is not actionable in its current state', [], { current: linkOut(cur) });
      }
      return r;
    }
    const rows = (await c.query('select * from public.trainer_clients where client_id = auth.uid() and status = any($1::text[]) order by created_at', [statuses])).rows as Row[];
    if (rows.length === 0) throw new HttpError(404, 'not_found', 'Resource not found');
    if (rows.length > 1) throw new HttpError(409, 'conflict', 'Multiple trainer links — specify link_id');
    return rows[0]!;
  };

  app.post('/v1/me/trainer/accept', async (req, reply) => {
    const b = parse(TrainerLinkAction, req.body ?? {});
    const out = await mutate(req, async (c) => {
      const link = await resolveMyLink(c, b.link_id, ['pending']);
      const { rows } = await c.query(
        `update public.trainer_clients set status = 'active', share_details = coalesce($2, share_details)
          where id = $1 and client_id = auth.uid() and status = 'pending' returning *`,
        [link.id, b.share_details ?? null],
      );
      return { status: 200, body: wrap(req, linkOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.post('/v1/me/trainer/end', async (req, reply) => {
    const b = parse(TrainerLinkAction, req.body ?? {});
    const out = await mutate(req, async (c) => {
      const link = await resolveMyLink(c, b.link_id, ['pending', 'active']);
      const { rows } = await c.query(
        `update public.trainer_clients set status = 'ended' where id = $1 and client_id = auth.uid() and status in ('pending','active') returning *`,
        [link.id],
      );
      return { status: 200, body: wrap(req, linkOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  // ---------- F50 SaaS administration center ----------
  // Every admin read/write goes through a SECURITY DEFINER RPC that re-checks
  // has_role(auth.uid(), 'admin') — no header or payload can elevate a caller.
  // Projections are operational fields only (identity, tier, counts, audit,
  // deletion status); photos, measurements, sets and food data are never returned.

  app.get('/v1/admin/users', async (req) => {
    const userId = await authenticate(req);
    const q = parse(AdminUsersQuery, req.query);
    const { rows } = await withUser(pool, userId, (c) => c.query('select public.admin_users($1,$2) as r', [q.page, q.page_size]));
    return wrap(req, rows[0].r, 0);
  });

  app.get('/v1/admin/users/:id', async (req) => {
    const userId = await authenticate(req);
    const { id } = parse(Params, req.params);
    const { rows } = await withUser(pool, userId, (c) => c.query('select public.admin_user_detail($1) as r', [id]));
    return wrap(req, rows[0].r, 0);
  });

  app.get('/v1/admin/audit-log', async (req) => {
    const userId = await authenticate(req);
    const q = parse(AdminAuditQuery, req.query);
    const { rows } = await withUser(pool, userId, (c) => c.query('select public.admin_audit_log($1) as r', [q.limit]));
    return wrap(req, rows[0].r, 0);
  });

  app.get('/v1/admin/deletions', async (req) => {
    const userId = await authenticate(req);
    const { rows } = await withUser(pool, userId, (c) => c.query('select public.admin_deletions() as r'));
    return wrap(req, rows[0].r, 0);
  });

  app.get('/v1/admin/stats', async (req) => {
    const userId = await authenticate(req);
    const { rows } = await withUser(pool, userId, (c) => c.query('select public.admin_stats() as r'));
    return wrap(req, rows[0].r, 0);
  });

  // Grants or revokes a role; audited inside admin_set_role; the last admin cannot
  // demote itself (409). Step-up auth: F50 requires a recent sign-in for sensitive
  // support actions, same window as account deletion.
  app.post('/v1/admin/users/:id/role', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const b = parse(AdminRoleUpdate, req.body);
    if ((await recentAuthAgeSeconds(req)) > REAUTH_WINDOW_SECONDS) {
      throw new HttpError(401, 'unauthenticated', 'Recent sign-in required for role changes');
    }
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query('select public.admin_set_role($1,$2) as r', [id, b.role]);
      return { status: 200, body: wrap(req, rows[0].r, 0) };
    });
    return reply.status(out.status).send(out.body);
  });
}
