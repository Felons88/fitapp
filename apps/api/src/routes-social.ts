import { z } from 'zod';
import type { FastifyReply, FastifyRequest } from 'fastify';
import { CreateChallenge, FriendRequestCreate, ProfileVisibility } from '@repsense/contracts';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

const Params = z.object({ id: z.string().uuid() });
const iso = (d: Date | string | null) => (d === null ? null : new Date(d).toISOString());
type Row = Record<string, any>;

const pairOut = (r: Row) => ({ id: r.id, owner_id: r.owner_id, friend_id: r.friend_id, status: r.status, blocked_by: r.blocked_by ?? null, version: r.version });
const challengeOut = (r: Row) => ({
  id: r.id, owner_id: r.owner_id, title: r.title, goal_type: r.goal_type, goal_target: r.goal_target,
  join_policy: r.join_policy, status: r.status, starts_at: iso(r.starts_at), ends_at: iso(r.ends_at), version: r.version,
});

export function registerSocialRoutes({ app, pool, authenticate, mutate, wrap, idemKey, parse }: Ctx) {
  // ---------- F43 friends and accountability ----------

  app.post('/v1/friends/requests', async (req, reply) => {
    const b = parse(FriendRequestCreate, req.body);
    const out = await mutate(req, async (c, userId) => {
      if (b.friend_id === userId) throw new HttpError(422, 'validation_failed', 'Invalid request', [{ field: 'friend_id', message: 'cannot friend yourself' }]);
      // A live pair (pending/accepted) or a block I placed is already a relationship.
      // A pair where the other side blocked me is invisible under RLS, so the
      // friendship_pairs_live unique index rejects that insert with 23505 -> 409.
      const dup = await c.query(
        `select id from public.friendship_pairs
          where status in ('pending','accepted','blocked')
            and ((owner_id = $1 and friend_id = $2) or (owner_id = $2 and friend_id = $1))`,
        [userId, b.friend_id],
      );
      if (dup.rows[0]) throw new HttpError(409, 'conflict', 'Friendship already exists');
      const { rows } = await c.query(
        `insert into public.friendship_pairs (id, owner_id, friend_id, status, client_operation_id)
         values ($1,$2,$3,'pending',$4) returning *`,
        [b.id, userId, b.friend_id, idemKey(req)],
      );
      return { status: 201, body: wrap(req, pairOut(rows[0]), 1) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/friends', async (req) => {
    const userId = await authenticate(req);
    const rows = await withUser(pool, userId, (c) => c.query('select * from public.friendship_pairs order by created_at').then((r) => r.rows as Row[]));
    const other = (r: Row) => (r.owner_id === userId ? r.friend_id : r.owner_id);
    return wrap(req, {
      friends: rows.filter((r) => r.status === 'accepted').map((r) => ({ id: r.id, friend_id: other(r), since: iso(r.updated_at) })),
      incoming: rows.filter((r) => r.status === 'pending' && r.friend_id === userId).map((r) => ({ id: r.id, from: r.owner_id, requested_at: iso(r.created_at) })),
      outgoing: rows.filter((r) => r.status === 'pending' && r.owner_id === userId).map((r) => ({ id: r.id, to: r.friend_id, requested_at: iso(r.created_at) })),
      blocked: rows.filter((r) => r.status === 'blocked').map((r) => ({ id: r.id, blocked_id: other(r) })),
    }, 0);
  });

  // Recipient responds to a pending request; both members can revoke/block.
  const respond = (to: 'accepted' | 'declined') => async (req: FastifyRequest, reply: FastifyReply) => {
    const { id } = parse(Params, req.params);
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query(`update public.friendship_pairs set status = $2 where id = $1 and friend_id = auth.uid() and status = 'pending' returning *`, [id, to]);
      if (!rows[0]) {
        const cur = (await c.query('select * from public.friendship_pairs where id = $1', [id])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        throw new HttpError(409, 'conflict', 'Request is not pending for you', [], { current: pairOut(cur) });
      }
      return { status: 200, body: wrap(req, pairOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  };
  app.post('/v1/friendships/:id/accept', respond('accepted'));
  app.post('/v1/friendships/:id/decline', respond('declined'));

  app.post('/v1/friendships/:id/revoke', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query(`update public.friendship_pairs set status = 'revoked' where id = $1 and status = 'accepted' returning *`, [id]);
      if (!rows[0]) {
        const cur = (await c.query('select * from public.friendship_pairs where id = $1', [id])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        throw new HttpError(409, 'conflict', 'Friendship is not active', [], { current: pairOut(cur) });
      }
      return { status: 200, body: wrap(req, pairOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.post('/v1/friendships/:id/block', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query(`update public.friendship_pairs set status = 'blocked', blocked_by = auth.uid() where id = $1 and status in ('pending','accepted') returning *`, [id]);
      if (!rows[0]) {
        const cur = (await c.query('select * from public.friendship_pairs where id = $1', [id])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        throw new HttpError(409, 'conflict', 'Friendship cannot be blocked from this state', [], { current: pairOut(cur) });
      }
      return { status: 200, body: wrap(req, pairOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.post('/v1/me/visibility', async (req, reply) => {
    const b = parse(ProfileVisibility, req.body);
    const out = await mutate(req, async (c, userId) => {
      const { rows } = await c.query(
        `insert into public.profile_visibility (owner_id, visibility) values ($1,$2)
         on conflict (owner_id) do update set visibility = $2 returning *`,
        [userId, b.visibility],
      );
      return { status: 200, body: wrap(req, { visibility: rows[0].visibility }, rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  // Gated by friendship + the friend's visibility setting inside the RPC.
  app.get('/v1/friends/:id/activity', async (req) => {
    const userId = await authenticate(req);
    const { id } = parse(Params, req.params);
    const { rows } = await withUser(pool, userId, (c) => c.query('select public.friend_activity($1) as a', [id]));
    return wrap(req, rows[0].a, 0);
  });

  // ---------- F46 fitness challenges ----------

  app.post('/v1/challenges', async (req, reply) => {
    const b = parse(CreateChallenge, req.body);
    const out = await mutate(req, async (c, userId) => {
      if (b.invite_ids.includes(userId)) throw new HttpError(422, 'validation_failed', 'Invalid request', [{ field: 'invite_ids', message: 'cannot invite yourself' }]);
      for (const m of b.invite_ids) {
        const ok = (await c.query('select public.is_friend($1) as ok', [m])).rows[0].ok;
        if (!ok) throw new HttpError(422, 'validation_failed', 'Invalid request', [{ field: 'invite_ids', message: 'invitees must be accepted friends' }]);
      }
      const { rows } = await c.query(
        `insert into public.challenges (id, owner_id, title, goal_type, goal_target, join_policy, status, starts_at, ends_at, client_operation_id)
         values ($1,$2,$3,$4,$5,$6,'active',$7,$8,$9) returning *`,
        [b.id, userId, b.title, b.goal_type, b.goal_target, b.join_policy, b.starts_at, b.ends_at, idemKey(req)],
      );
      await c.query(`insert into public.challenge_members (challenge_id, owner_id, status) values ($1,$2,'joined')`, [b.id, userId]);
      for (const m of b.invite_ids) {
        await c.query(`insert into public.challenge_members (challenge_id, owner_id, status) values ($1,$2,'invited')`, [b.id, m]);
      }
      return { status: 201, body: wrap(req, challengeOut(rows[0]), 1) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/challenges', async (req) => {
    const userId = await authenticate(req);
    const rows = await withUser(pool, userId, (c) =>
      c.query(
        `select ch.*, m.status as my_status from public.challenges ch
          left join public.challenge_members m on m.challenge_id = ch.id and m.owner_id = auth.uid()
         order by ch.created_at desc`,
      ).then((r) => r.rows as Row[]),
    );
    return wrap(req, rows.map((r) => ({ ...challengeOut(r), my_status: r.my_status ?? null })), 0);
  });

  app.get('/v1/challenges/:id', async (req) => {
    const userId = await authenticate(req);
    const { id } = parse(Params, req.params);
    const out = await withUser(pool, userId, async (c) => {
      const ch = (await c.query('select * from public.challenges where id = $1', [id])).rows[0];
      if (!ch) throw new HttpError(404, 'not_found', 'Resource not found');
      const members = (await c.query('select owner_id, status, created_at from public.challenge_members where challenge_id = $1 order by created_at', [id])).rows as Row[];
      return { ch, members };
    });
    return wrap(req, { ...challengeOut(out.ch), members: out.members.map((m) => ({ member_id: m.owner_id, status: m.status, since: iso(m.created_at) })) }, out.ch.version);
  });

  app.post('/v1/challenges/:id/join', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const out = await mutate(req, async (c) => {
      const upd = await c.query(
        `update public.challenge_members set status = 'joined'
          where challenge_id = $1 and owner_id = auth.uid() and status = 'invited'
            and exists (select 1 from public.challenges x where x.id = $1 and x.status = 'active')
         returning *`,
        [id],
      );
      const row = upd.rows[0] ?? (await c.query(`insert into public.challenge_members (challenge_id, owner_id, status) values ($1, auth.uid(), 'joined') returning *`, [id])).rows[0];
      return { status: 200, body: wrap(req, { challenge_id: row.challenge_id, status: row.status }, row.version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.post('/v1/challenges/:id/leave', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query(`update public.challenge_members set status = 'left' where challenge_id = $1 and owner_id = auth.uid() and status in ('invited','joined') returning *`, [id]);
      if (!rows[0]) throw new HttpError(404, 'not_found', 'Resource not found');
      return { status: 200, body: wrap(req, { challenge_id: id, status: rows[0].status }, rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.post('/v1/challenges/:id/end', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const out = await mutate(req, async (c, userId) => {
      const { rows } = await c.query(`update public.challenges set status = 'ended' where id = $1 and owner_id = auth.uid() and status = 'active' returning *`, [id]);
      if (!rows[0]) {
        const cur = (await c.query('select * from public.challenges where id = $1', [id])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        if (cur.owner_id !== userId) throw new HttpError(403, 'forbidden', 'Only the challenge owner can end it');
        throw new HttpError(409, 'conflict', 'Challenge is not active', [], { current: challengeOut(cur) });
      }
      return { status: 200, body: wrap(req, challengeOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  // Member progress is computed by the RPC from real workout data; non-members are denied.
  app.get('/v1/challenges/:id/progress', async (req) => {
    const userId = await authenticate(req);
    const { id } = parse(Params, req.params);
    const { rows } = await withUser(pool, userId, (c) => c.query('select member_id, value from public.challenge_progress($1)', [id]));
    return wrap(req, { challenge_id: id, progress: (rows as Row[]).map((r) => ({ member_id: r.member_id, value: Number(r.value) })) }, 0);
  });
}
