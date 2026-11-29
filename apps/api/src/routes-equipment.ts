import { z } from 'zod';
import { SandboxEquipmentClassifier, type EquipmentClassifier } from '@repsense/providers';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

const CreateScan = z.object({ id: z.string().uuid(), image_ref: z.string().min(1).max(500) }).strict();
const ConfirmScan = z.object({ equipment_id: z.string().uuid(), confirmed: z.boolean() }).strict();
const Params = z.object({ id: z.string().uuid() });
const iso = (d: Date | string | null) => (d === null ? null : new Date(d).toISOString());
const scanOut = (r: Record<string, unknown>) => ({
  id: r.id, image_ref: r.image_ref, candidates: r.candidates, classifier_source: r.classifier_source,
  confirmed_equipment_id: r.confirmed_equipment_id, status: r.status,
  created_at: iso(r.created_at as string), version: r.version,
});

/** F15: equipment scan. Sandbox classifier returns zero candidates honestly —
 * the user picks from the catalog and confirms; no fabricated detections. */
export function registerEquipmentRoutes(ctx: Ctx, classifier: EquipmentClassifier = new SandboxEquipmentClassifier()): void {
  const { app, pool, authenticate, wrap, parse, mutate, idemKey } = ctx;

  app.get('/v1/equipment', async (req) => {
    const userId = await authenticate(req);
    const rows = await withUser(pool, userId, (c) => c.query('select id, slug, name, category from public.equipment where published order by category, name').then((r) => r.rows));
    return wrap(req, { equipment: rows }, 0);
  });

  app.post('/v1/equipment/scan', async (req, reply) => {
    const b = parse(CreateScan, req.body);
    const out = await mutate(req, async (c) => {
      const r = await classifier.classify(b.image_ref);
      const { rows } = await c.query(
        'insert into public.equipment_scans (id, owner_id, image_ref, candidates, classifier_source, client_operation_id) values ($1, auth.uid(), $2, $3, $4, $5) returning *',
        [b.id, b.image_ref, JSON.stringify(r.candidates), r.sandbox ? 'sandbox' : 'vision_model', idemKey(req)]);
      return { status: 201, body: wrap(req, { scan: scanOut(rows[0]), classifier: classifier.status() }, rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/equipment/scans', async (req) => {
    const userId = await authenticate(req);
    const rows = await withUser(pool, userId, (c) => c.query('select * from public.equipment_scans order by created_at desc limit 100').then((r) => r.rows));
    return wrap(req, { scans: rows.map(scanOut) }, 0);
  });

  app.post('/v1/equipment/scans/:id/confirm', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const b = parse(ConfirmScan, req.body);
    const out = await mutate(req, async (c, userId) => {
      const ifMatch = req.headers['if-match'];
      const expected = typeof ifMatch === 'string' ? Number(ifMatch.replaceAll('"', '')) : NaN;
      if (!Number.isInteger(expected)) throw new HttpError(422, 'validation_failed', 'If-Match header required', [{ field: 'if-match', message: 'quoted version integer required' }]);
      const cur = await c.query('select * from public.equipment_scans where id = $1', [id]).then((r) => r.rows[0]);
      if (!cur) throw new HttpError(404, 'not_found', 'Scan not found');
      if (cur.version !== expected) throw new HttpError(409, 'conflict', 'Scan changed', undefined, { current: cur.version });
      if (cur.status !== 'unconfirmed') throw new HttpError(409, 'conflict', 'Scan already resolved', undefined, { current: cur.status });
      if (b.confirmed) {
        const eq = await c.query('select id from public.equipment where id = $1 and published', [b.equipment_id]).then((r) => r.rows[0]);
        if (!eq) throw new HttpError(422, 'validation_failed', 'Unknown equipment', [{ field: 'equipment_id', message: 'not in the published catalog' }]);
      }
      const { rows } = await c.query(
        "update public.equipment_scans set status = $2, confirmed_equipment_id = $3 where id = $1 returning *",
        [id, b.confirmed ? 'confirmed' : 'rejected', b.confirmed ? b.equipment_id : null]);
      return { status: 200, body: wrap(req, scanOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });
}
