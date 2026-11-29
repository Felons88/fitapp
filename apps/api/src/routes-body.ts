import { z } from 'zod';
import type { FastifyRequest } from 'fastify';
import {
  CompletePhotoUpload,
  CreateMeasurement,
  IfMatchHeader,
  MeasurementQuery,
  PatchMeasurement,
  PatchPhoto,
  PhotoCompareQuery,
  PhotoUploadIntent,
} from '@repsense/contracts';
import { SandboxStorage, type StorageProvider } from '@repsense/providers';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

const Params = z.object({ id: z.string().uuid() });
type Row = Record<string, any>;
const dstr = (d: Date | string | null): string | null => (d === null ? null : typeof d === 'string' ? d.slice(0, 10) : new Date(d).toISOString().slice(0, 10));

const measurementOut = (r: Row) => ({
  id: r.id, owner_id: r.owner_id, measured_on: dstr(r.measured_on), kind: r.kind,
  value: Number(r.value), unit: r.unit, notes: r.notes ?? null, version: r.version,
});
// url: production mints a short-lived signed download URL for uploaded rows; the sandbox
// adapter has no object endpoint, so url is honestly null (never a fabricated link).
const photoOut = (r: Row, url: string | null = null) => ({
  id: r.id, owner_id: r.owner_id, taken_on: dstr(r.taken_on), storage_key: r.storage_key ?? null,
  url, status: r.status, visibility: r.visibility, width: r.width ?? null, height: r.height ?? null,
  caption: r.caption ?? null, is_sandbox: r.is_sandbox, version: r.version,
});

// Plausibility bounds per kind, expressed in the owner's stored unit (F27: implausible input -> field-level 422).
const BOUNDS: Record<string, Record<string, [number, number]>> = {
  weight: { kg: [20, 400], lb: [44, 880] },
  bodyfat_pct: { pct: [1, 70] },
  waist: { cm: [30, 300], in: [12, 120] },
  chest: { cm: [40, 300], in: [16, 120] },
  hip: { cm: [40, 300], in: [16, 120] },
  thigh: { cm: [20, 200], in: [8, 80] },
  arm: { cm: [10, 100], in: [4, 40] },
  neck: { cm: [15, 80], in: [6, 32] },
};
const unitFor = (kind: string, system: string) =>
  kind === 'bodyfat_pct' ? 'pct' : kind === 'weight' ? (system === 'imperial' ? 'lb' : 'kg') : system === 'imperial' ? 'in' : 'cm';
const checkValue = (kind: string, unit: string, value: number) => {
  const b = BOUNDS[kind]?.[unit];
  if (!b || value < b[0] || value > b[1]) {
    throw new HttpError(422, 'validation_failed', 'Invalid request', [
      { field: 'value', message: `implausible ${kind} value; expected ${b ? `${b[0]}-${b[1]}` : 'a positive number in a known'} ${unit}` },
    ]);
  }
};

export function registerBodyRoutes({ app, pool, authenticate, mutate, wrap, idemKey, parse }: Ctx) {
  const version = (req: FastifyRequest) => Number(parse(IfMatchHeader, req.headers['if-match']).slice(1, -1));

  const unitSystemOf = async (c: { query: (s: string, v?: unknown[]) => Promise<{ rows: Row[] }> }, userId: string) =>
    ((await c.query('select unit_system from public.profiles where owner_id = $1', [userId])).rows[0]?.unit_system as string | undefined) ?? 'metric';

  // ---------- F27 body measurements ----------

  app.post('/v1/measurements', async (req, reply) => {
    const b = parse(CreateMeasurement, req.body);
    const out = await mutate(req, async (c, userId) => {
      const unit = unitFor(b.kind, await unitSystemOf(c, userId));
      checkValue(b.kind, unit, b.value);
      const { rows } = await c.query(
        `insert into public.body_measurements (id, owner_id, measured_on, kind, value, unit, notes, client_operation_id)
         values ($1,$2,$3,$4,$5,$6,$7,$8) returning *`,
        [b.id, userId, b.measured_on, b.kind, b.value, unit, b.notes ?? null, idemKey(req)],
      );
      return { status: 201, body: wrap(req, measurementOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/measurements', async (req) => {
    const userId = await authenticate(req);
    const q = parse(MeasurementQuery, req.query);
    const rows = await withUser(pool, userId, (c) =>
      c
        .query(
          `select * from public.body_measurements
            where ($1::text is null or kind = $1)
              and ($2::date is null or measured_on >= $2)
              and ($3::date is null or measured_on <= $3)
            order by measured_on desc, created_at desc limit 500`,
          [q.kind ?? null, q.from ?? null, q.to ?? null],
        )
        .then((r) => r.rows as Row[]),
    );
    return wrap(req, rows.map(measurementOut), 0);
  });

  // Most recent measurement per kind (for the dashboard "current" chips).
  app.get('/v1/measurements/latest', async (req) => {
    const userId = await authenticate(req);
    const rows = await withUser(pool, userId, (c) =>
      c.query('select distinct on (kind) * from public.body_measurements order by kind, measured_on desc, created_at desc').then((r) => r.rows as Row[]),
    );
    return wrap(req, rows.map(measurementOut), 0);
  });

  app.patch('/v1/measurements/:id', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const b = parse(PatchMeasurement, req.body);
    const expected = version(req);
    const out = await mutate(req, async (c) => {
      if (b.value !== undefined) {
        const cur = (await c.query('select kind, unit from public.body_measurements where id = $1', [id])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        checkValue(cur.kind, cur.unit, b.value);
      }
      const { rows } = await c.query(
        `update public.body_measurements set
           measured_on = coalesce($3, measured_on),
           value = coalesce($4, value),
           notes = case when $5::boolean then $6 else notes end
         where id = $1 and version = $2 returning *`,
        [id, expected, b.measured_on ?? null, b.value ?? null, b.notes !== undefined, b.notes ?? null],
      );
      if (!rows[0]) {
        const cur = (await c.query('select * from public.body_measurements where id = $1', [id])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        throw new HttpError(409, 'conflict', 'Stale version', [], { current: measurementOut(cur) });
      }
      return { status: 200, body: wrap(req, measurementOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.delete('/v1/measurements/:id', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query('delete from public.body_measurements where id = $1 returning id', [id]);
      if (!rows[0]) throw new HttpError(404, 'not_found', 'Resource not found');
      return { status: 200, body: wrap(req, { id, deleted: true }, 0) };
    });
    return reply.status(out.status).send(out.body);
  });

  // ---------- F25 private progress photo timeline ----------

  // BLOCKER: no object-storage credentials exist in this environment, so the real
  // Supabase Storage adapter cannot be wired. SandboxStorage is a labeled stub — it never
  // fabricates bytes or URLs. Wire a live StorageProvider behind this same interface
  // when storage credentials land in the orchestrator blockers ledger.
  const storage: StorageProvider = new SandboxStorage();
  const keyRe = (uid: string) => new RegExp(`^photos/${uid}/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`);

  // Records the intent + metadata row ('pending_upload'). Production would return a
  // short-lived signed PUT URL for photos/{uid}/{photo_id}; sandbox honestly reports
  // upload_url: null with an explicit adapter label so nothing pretends to be live.
  app.post('/v1/photos/upload-intent', async (req, reply) => {
    const b = parse(PhotoUploadIntent, req.body);
    const out = await mutate(req, async (c, userId) => {
      const st = storage.status();
      const { rows } = await c.query(
        `insert into public.progress_photos (id, owner_id, taken_on, width, height, caption, is_sandbox, client_operation_id)
         values ($1,$2,$3,$4,$5,$6,$7,$8) returning *`,
        [b.id, userId, b.taken_on, b.width ?? null, b.height ?? null, b.caption ?? null, st.adapter === 'sandbox', idemKey(req)],
      );
      const uploadUrl = st.adapter === 'live' ? null : null; // live adapter: mint signed PUT URL here
      return {
        status: 201,
        body: wrap(req, { photo_id: rows[0].id, upload_url: uploadUrl, status: st.adapter, provider: st.provider }, rows[0].version),
      };
    });
    return reply.status(out.status).send(out.body);
  });

  // Marks a pending row uploaded once storage returns a key. The sandbox adapter cannot
  // return keys itself, so the client supplies storage_key — strictly validated to the
  // caller's own prefix photos/{uid}/{uuid} and the row is stamped is_sandbox = true.
  app.post('/v1/photos/:id/complete', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const b = parse(CompletePhotoUpload, req.body);
    const out = await mutate(req, async (c, userId) => {
      if (!keyRe(userId).test(b.storage_key)) {
        throw new HttpError(422, 'validation_failed', 'Invalid request', [
          { field: 'storage_key', message: `must match photos/${userId}/{uuid} — keys outside the caller's prefix are rejected` },
        ]);
      }
      const { rows } = await c.query(
        `update public.progress_photos set storage_key = $2, status = 'uploaded', is_sandbox = $3
         where id = $1 and status = 'pending_upload' returning *`,
        [id, b.storage_key, storage.status().adapter === 'sandbox'],
      );
      if (!rows[0]) {
        const cur = (await c.query('select * from public.progress_photos where id = $1', [id])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        throw new HttpError(409, 'conflict', 'Photo upload is already completed', [], { current: photoOut(cur) });
      }
      return { status: 200, body: wrap(req, photoOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/photos', async (req) => {
    const userId = await authenticate(req);
    const rows = await withUser(pool, userId, (c) =>
      c.query('select * from public.progress_photos order by taken_on desc, created_at desc limit 200').then((r) => r.rows as Row[]),
    );
    return wrap(req, rows.map((r) => photoOut(r)), 0);
  });

  // Side-by-side pair for the timeline UI (F26 groundwork — returns raw metadata only,
  // not a rendered comparison). Either id foreign or unknown -> 404, no metadata leak.
  app.get('/v1/photos/compare', async (req) => {
    const userId = await authenticate(req);
    const q = parse(PhotoCompareQuery, req.query);
    const rows = await withUser(pool, userId, (c) =>
      c.query('select * from public.progress_photos where id = any($1::uuid[])', [[q.a, q.b]]).then((r) => r.rows as Row[]),
    );
    const a = rows.find((r) => r.id === q.a);
    const b = rows.find((r) => r.id === q.b);
    if (!a || !b) throw new HttpError(404, 'not_found', 'Resource not found');
    return wrap(req, { a: photoOut(a), b: photoOut(b) }, 0);
  });

  app.get('/v1/photos/:id', async (req) => {
    const userId = await authenticate(req);
    const { id } = parse(Params, req.params);
    const row = await withUser(pool, userId, (c) => c.query('select * from public.progress_photos where id = $1', [id]).then((r) => r.rows[0] as Row | undefined));
    if (!row) throw new HttpError(404, 'not_found', 'Resource not found');
    return wrap(req, photoOut(row), row.version);
  });

  app.patch('/v1/photos/:id', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const b = parse(PatchPhoto, req.body);
    const expected = version(req);
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query('update public.progress_photos set caption = $3 where id = $1 and version = $2 returning *', [id, expected, b.caption]);
      if (!rows[0]) {
        const cur = (await c.query('select * from public.progress_photos where id = $1', [id])).rows[0];
        if (!cur) throw new HttpError(404, 'not_found', 'Resource not found');
        throw new HttpError(409, 'conflict', 'Stale version', [], { current: photoOut(cur) });
      }
      return { status: 200, body: wrap(req, photoOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  // Removes the metadata row. Production must also enqueue a storage purge of
  // photos/{owner}/{uuid} (purge intent); the sandbox adapter holds no objects,
  // so there is honestly nothing to reclaim here.
  app.delete('/v1/photos/:id', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query('delete from public.progress_photos where id = $1 returning id', [id]);
      if (!rows[0]) throw new HttpError(404, 'not_found', 'Resource not found');
      return { status: 200, body: wrap(req, { id, deleted: true }, 0) };
    });
    return reply.status(out.status).send(out.body);
  });
}
