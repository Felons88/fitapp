import { z } from 'zod';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

// F20: offline-mode sync journal. Clients drain queued local mutations to
// their real endpoints (idempotent); this endpoint records each drained
// operation for audit/reconcile. status/result are server-set — the client
// supplies only kind + payload describing what it applied.
const Op = z.object({
  id: z.string().uuid(),
  kind: z.string().regex(/^[a-z][a-z0-9_.]{1,60}$/),
  payload: z.record(z.string(), z.unknown()).default({}),
});

export function registerSyncRoutes({ app, pool, authenticate, wrap, parse, mutate, idemKey }: Ctx): void {
  app.get('/v1/sync/operations', async (req) => {
    const userId = await authenticate(req);
    const rows = await withUser(pool, userId, (c) => c.query(
      `select id, client_operation_id, kind, status, result, created_at
         from public.sync_operations order by created_at desc limit 200`).then((r) => r.rows));
    return wrap(req, { operations: rows }, 0);
  });

  app.post('/v1/sync/operations', async (req, reply) => {
    const b = parse(Op, req.body);
    const out = await mutate(req, async (c) => {
      const { rows, rowCount } = await c.query(
        `insert into public.sync_operations (id, owner_id, client_operation_id, kind, payload, status, result)
         values ($1, auth.uid(), $2, $3, $4, 'applied', '{}')
         on conflict (owner_id, client_operation_id) do nothing
         returning id, client_operation_id, kind, status, created_at`,
        [b.id, idemKey(req), b.kind, JSON.stringify(b.payload)]);
      if (rowCount === 0) {
        const { rows: ex } = await c.query(
          `select id, client_operation_id, kind, status, created_at from public.sync_operations
            where owner_id = auth.uid() and client_operation_id = $1`, [idemKey(req)]);
        return { status: 200, body: wrap(req, { operation: ex[0], deduplicated: true }, 0) };
      }
      return { status: 201, body: wrap(req, { operation: rows[0], deduplicated: false }, 0) };
    });
    return reply.status(out.status).send(out.body);
  });
}
