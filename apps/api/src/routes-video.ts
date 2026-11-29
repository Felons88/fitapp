import { z } from 'zod';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

const CreateReview = z.object({
  id: z.string().uuid(),
  exercise_id: z.string().uuid().nullish(),
  duration_seconds: z.number().int().min(1).max(600).nullish(),
  consent_media: z.literal(true),
}).strict();
const Params = z.object({ id: z.string().uuid() });
const iso = (d: Date | string | null) => (d === null ? null : new Date(d).toISOString());
const rowOut = (r: Record<string, unknown>) => ({
  id: r.id, exercise_id: r.exercise_id, storage_key: r.storage_key, duration_seconds: r.duration_seconds,
  status: r.status, observations: r.observations, analysis_source: r.analysis_source,
  created_at: iso(r.created_at as string), version: r.version,
});

/**
 * F28: video review lifecycle. Honest states: upload-intent returns
 * upload_url=null (no storage provider), review requests sit 'queued' because
 * no analyzer worker exists yet, and the client can cancel. observations stays
 * empty — never fabricate technique notes.
 */
export function registerVideoRoutes({ app, pool, authenticate, wrap, parse, mutate, idemKey }: Ctx): void {

  app.post('/v1/videos/review', async (req, reply) => {
    const b = parse(CreateReview, req.body);
    const out = await mutate(req, async (c, userId) => {
      if (b.exercise_id) {
        const ex = await c.query('select id from public.exercises where id = $1 and status = $2', [b.exercise_id, 'published']).then((r) => r.rows[0]);
        if (!ex) throw new HttpError(422, 'validation_failed', 'Unknown exercise', [{ field: 'exercise_id', message: 'not a published exercise' }]);
      }
      const { rows } = await c.query(
        "insert into public.video_reviews (id, owner_id, exercise_id, duration_seconds, consent_media, status, client_operation_id) values ($1, auth.uid(), $2, $3, true, 'queued', $4) returning *",
        [b.id, b.exercise_id ?? null, b.duration_seconds ?? null, idemKey(req)]);
      return { status: 201, body: wrap(req, { review: rowOut(rows[0]), upload_url: null, upload_status: 'sandbox', note: 'clip storage and analysis are not connected — the review stays queued' }, rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  app.get('/v1/videos/reviews', async (req) => {
    const userId = await authenticate(req);
    const rows = await withUser(pool, userId, (c) => c.query('select * from public.video_reviews order by created_at desc limit 100').then((r) => r.rows));
    return wrap(req, { reviews: rows.map(rowOut) }, 0);
  });

  app.get('/v1/videos/review/:id', async (req) => {
    const userId = await authenticate(req);
    const { id } = parse(Params, req.params);
    const row = await withUser(pool, userId, (c) => c.query('select * from public.video_reviews where id = $1', [id]).then((r) => r.rows[0]));
    if (!row) throw new HttpError(404, 'not_found', 'Review not found');
    return wrap(req, rowOut(row), row.version);
  });

  app.post('/v1/videos/review/:id/cancel', async (req, reply) => {
    const { id } = parse(Params, req.params);
    const out = await mutate(req, async (c) => {
      const ifMatch = req.headers['if-match'];
      const expected = typeof ifMatch === 'string' ? Number(ifMatch.replaceAll('"', '')) : NaN;
      if (!Number.isInteger(expected)) throw new HttpError(422, 'validation_failed', 'If-Match header required', [{ field: 'if-match', message: 'quoted version integer required' }]);
      const cur = await c.query('select version, status from public.video_reviews where id = $1', [id]).then((r) => r.rows[0]);
      if (!cur) throw new HttpError(404, 'not_found', 'Review not found');
      if (cur.version !== expected) throw new HttpError(409, 'conflict', 'Review changed', undefined, { current: cur.version });
      if (cur.status === 'completed' || cur.status === 'cancelled') throw new HttpError(409, 'conflict', `Cannot cancel a ${cur.status} review`, undefined, { current: cur.status });
      const { rows } = await c.query("update public.video_reviews set status = 'cancelled' where id = $1 returning *", [id]);
      return { status: 200, body: wrap(req, rowOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });
}
