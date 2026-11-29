import { z } from 'zod';
import { PROTOCOLS, compare, getProtocol, validateResult } from '@repsense/domain';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

const CreateResult = z.object({
  id: z.string().uuid(),
  protocol: z.string().regex(/^[a-z][a-z0-9_]{1,40}$/),
  value: z.number().finite(),
  local_date: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
  conditions: z.object({ fatigued: z.boolean().optional(), notes: z.string().max(500).optional() }).strict().optional(),
}).strict();

const rowOut = (r: Record<string, unknown>) => ({
  id: r.id, protocol: r.protocol, value: Number(r.value), metric: r.metric,
  conditions: r.conditions, local_date: r.local_date, created_at: r.created_at, version: r.version,
});

/**
 * F30: fitness assessments. The protocol catalog is the domain's fixed list —
 * recording a result validates protocol+range server-side; comparing only ever
 * runs within one protocol (benchmarks aren't cross-comparable).
 */
export function registerAssessmentRoutes({ app, pool, authenticate, wrap, parse, mutate, idemKey }: Ctx) {
  app.get('/v1/assessments/protocols', async (req) => {
    await authenticate(req);
    return wrap(req, { protocols: PROTOCOLS }, 0);
  });

  app.get('/v1/assessments', async (req) => {
    const userId = await authenticate(req);
    const q = req.query as { protocol?: string };
    if (q.protocol !== undefined && !getProtocol(q.protocol)) {
      throw new HttpError(422, 'validation_failed', 'Unknown protocol', [{ field: 'protocol', message: 'not in catalog' }]);
    }
    const rows = await withUser(pool, userId, (c) => c.query(
      `select id, protocol, value, metric, conditions, local_date::text, created_at, version
         from public.assessment_results ${q.protocol ? 'where protocol = $1' : ''} order by local_date, created_at`,
      q.protocol ? [q.protocol] : [],
    ).then((r) => r.rows));
    return wrap(req, { results: rows.map(rowOut) }, 0);
  });

  app.post('/v1/assessments', async (req, reply) => {
    const b = parse(CreateResult, req.body);
    const v = validateResult({ protocol: b.protocol, value: b.value });
    if (!v.ok) throw new HttpError(422, 'validation_failed', v.reason, [{ field: 'value', message: v.reason }]);
    const p = getProtocol(b.protocol)!;
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query(
        `insert into public.assessment_results (id, owner_id, protocol, value, metric, conditions, local_date, client_operation_id)
         values ($1, auth.uid(), $2, $3, $4, $5, $6, $7) returning id, protocol, value, metric, conditions, local_date::text, created_at, version`,
        [b.id, b.protocol, b.value, p.metric, JSON.stringify(b.conditions ?? {}), b.local_date, idemKey(req)]);
      return { status: 201, body: wrap(req, rowOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/assessments/:protocol/compare', async (req) => {
    const userId = await authenticate(req);
    const { protocol } = req.params as { protocol: string };
    type Conds = { fatigued?: boolean };
    type Row = { protocol: string; value: number | string; conditions: Conds };
    const history = await withUser(pool, userId, (c) => c.query(
      'select protocol, value, conditions from public.assessment_results order by local_date, created_at',
    ).then((r) => (r.rows as Row[]).map((x) => ({ protocol: x.protocol, value: Number(x.value), conditions: x.conditions }))));
    const c = compare(history, protocol);
    if (c.status === 'invalid') throw new HttpError(404, 'not_found', c.reason);
    return wrap(req, c, 0);
  });

  app.delete('/v1/assessments/:id', async (req, reply) => {
    const { id } = req.params as { id: string };
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query('delete from public.assessment_results where id = $1 returning id', [id]);
      if (rows.length === 0) throw new HttpError(404, 'not_found', 'Result not found');
      return { status: 200, body: wrap(req, { id, deleted: true }, 0) };
    });
    return reply.status(out.status).send(out.body);
  });
}
