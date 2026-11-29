import { z } from 'zod';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

const CreateEntry = z.object({
  id: z.string().uuid(),
  local_date: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
  body: z.string().min(1).max(10_000),
  entry_kind: z.enum(['written', 'dictated']).default('written'),
}).strict();
const PatchEntry = z.object({ body: z.string().min(1).max(10_000) }).strict();
const Params = z.object({ id: z.string().uuid() });
const iso = (d: Date | string | null) => (d === null ? null : new Date(d).toISOString());
const rowOut = (r: Record<string, unknown>) => ({
  id: r.id, local_date: r.local_date, body: r.body, entry_kind: r.entry_kind,
  ai_summary: r.ai_summary, ai_summary_source: r.ai_summary_source,
  created_at: iso(r.created_at as string), updated_at: iso(r.updated_at as string), version: r.version,
});

/** F45: private journal. AI summary field stays null until a consented, labeled
 * summarizer exists — the sandbox path stamps source='sandbox', never 'ai_assisted'. */
export function registerJournalRoutes({ app, pool, authenticate, wrap, parse, mutate, idemKey }: Ctx) {

  app.post('/v1/journal', async (req, reply) => {
    const b = parse(CreateEntry, req.body);
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query(
        'insert into public.journal_entries (id, owner_id, local_date, body, entry_kind, client_operation_id) values ($1, auth.uid(), $2, $3, $4, $5) returning *',
        [b.id, b.local_date, b.body, b.entry_kind, idemKey(req)]);
      return { status: 201, body: wrap(req, rowOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/journal', async (req) => {
    const userId = await authenticate(req);
    const q = req.query as { limit?: string; offset?: string };
    const limit = Math.min(Number(q.limit ?? 50) || 50, 200), offset = Number(q.offset ?? 0) || 0;
    const rows = await withUser(pool, userId, (c) =>
      c.query('select * from public.journal_entries order by local_date desc, created_at desc limit $1 offset $2', [limit, offset]).then((r) => r.rows));
    return wrap(req, { entries: rows.map(rowOut) }, 0);
  });

  app.get('/v1/journal/:id', async (req) => {
    const userId = await authenticate(req);
    const { id } = parse(Params, req.params);
    const row = await withUser(pool, userId, (c) => c.query('select * from public.journal_entries where id = $1', [id]).then((r) => r.rows[0]));
    if (!row) throw new HttpError(404, 'not_found', 'Entry not found');
    return wrap(req, rowOut(row), row.version);
  });

  app.patch('/v1/journal/:id', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const b = parse(PatchEntry, req.body);
    const out = await mutate(req, async (c, userId) => {
      const ifMatch = req.headers['if-match'];
      const expected = typeof ifMatch === 'string' ? Number(ifMatch.replaceAll('"', '')) : NaN;
      if (!Number.isInteger(expected)) throw new HttpError(422, 'validation_failed', 'If-Match header required', [{ field: 'if-match', message: 'quoted version integer required' }]);
      const cur = await c.query('select version from public.journal_entries where id = $1', [id]).then((r) => r.rows[0]);
      if (!cur) throw new HttpError(404, 'not_found', 'Entry not found');
      if (cur.version !== expected) throw new HttpError(409, 'conflict', 'Entry changed', undefined, { current: cur.version });
      const { rows } = await c.query('update public.journal_entries set body = $2 where id = $1 returning *', [id, b.body]);
      return { status: 200, body: wrap(req, rowOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.delete('/v1/journal/:id', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const out = await mutate(req, async (c) => {
      const ifMatch = req.headers['if-match'];
      const expected = typeof ifMatch === 'string' ? Number(ifMatch.replaceAll('"', '')) : NaN;
      if (!Number.isInteger(expected)) throw new HttpError(422, 'validation_failed', 'If-Match header required', [{ field: 'if-match', message: 'quoted version integer required' }]);
      const { rows } = await c.query('delete from public.journal_entries where id = $1 and version = $2 returning id', [id, expected]);
      if (!rows.length) {
        const exists = await c.query('select version from public.journal_entries where id = $1', [id]).then((r) => r.rows[0]);
        if (!exists) throw new HttpError(404, 'not_found', 'Entry not found');
        throw new HttpError(409, 'conflict', 'Entry changed', undefined, { current: exists.version });
      }
      return { status: 200, body: wrap(req, { id, deleted: true }, 0) };
    });
    return reply.status(out.status).send(out.body);
  });
}
