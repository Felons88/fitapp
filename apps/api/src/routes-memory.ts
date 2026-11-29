import { z } from 'zod';
import type { PoolClient } from 'pg';
import { IfMatchHeader, MemoryContextQuery, MemoryKey, UpsertMemory } from '@repsense/contracts';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

const Params = z.object({ key: MemoryKey });
const iso = (d: Date | string | null) => (d === null ? null : new Date(d).toISOString());
type Row = Record<string, any>;

const memOut = (r: Row) => ({
  key: r.key,
  value: r.value,
  provenance: r.provenance,
  confidence: Number(r.confidence),
  // ai_inferred rows are never certain (DB enforces confidence < 1); flag them
  // so clients confirm before treating them as fact.
  provisional: r.provenance === 'ai_inferred',
  consent_basis: r.consent_basis,
  updated_at: iso(r.updated_at),
  version: r.version,
});

/**
 * Personalization consent gate (F10): the spec names the consent purpose
 * 'personalization'; 'coach_memory' is accepted as the equivalent grant so the
 * existing privacy API surface can record it. The latest event across both
 * purpose names wins — a fresh revoke of either blocks AI reads and writes.
 */
async function requirePersonalizationConsent(c: PoolClient) {
  const { rows } = await c.query(
    `select granted from public.consent_events
      where owner_id = auth.uid() and purpose in ('personalization','coach_memory')
      order by created_at desc limit 1`,
  );
  if (rows[0]?.granted !== true) {
    throw new HttpError(403, 'forbidden', 'Personalization consent is required');
  }
}

export function registerMemoryRoutes({ app, pool, authenticate, mutate, wrap, parse }: Ctx) {
  const ifMatch = (req: { headers: Record<string, unknown> }) => {
    const raw = req.headers['if-match'];
    if (raw === undefined) return null;
    return Number(parse(IfMatchHeader, raw).slice(1, -1));
  };

  // Inspect everything the coach remembers about me, with provenance.
  // Owner data inspection is never consent-gated.
  app.get('/v1/me/memory', async (req) => {
    const userId = await authenticate(req);
    const rows = await withUser(pool, userId, (c) => c.query('select * from public.coach_memory order by key').then((r) => r.rows as Row[]));
    return wrap(req, rows.map(memOut), 0);
  });

  // AI-facing retrieval: returns only keys consented for the requested purpose.
  // A key with consent_basis 'personalization' serves every purpose.
  app.get('/v1/me/memory/context', async (req) => {
    const userId = await authenticate(req);
    const q = parse(MemoryContextQuery, req.query);
    const rows = await withUser(pool, userId, async (c) => {
      await requirePersonalizationConsent(c);
      const r = await c.query(
        `select * from public.coach_memory
          where consent_basis in ('personalization', $1) order by key`,
        [q.purpose],
      );
      return r.rows as Row[];
    });
    return wrap(req, { purpose: q.purpose, memories: rows.map(memOut) }, 0);
  });

  // Create or edit a memory. Every client write asserts fact: provenance is
  // pinned to 'user_stated' (RLS also forbids minting inferred rows). Edits
  // require If-Match against the current version.
  app.put('/v1/me/memory/:key', async (req, reply) => {
    const { key } = parse(Params, req.params);
    const raw = (req.body ?? {}) as Record<string, unknown>;
    if (!('value' in raw)) {
      throw new HttpError(422, 'validation_failed', 'Invalid request', [{ field: 'value', message: 'value is required' }]);
    }
    const b = parse(UpsertMemory, raw);
    const expected = ifMatch(req);
    const out = await mutate(req, async (c) => {
      await requirePersonalizationConsent(c);
      const cur = (await c.query('select * from public.coach_memory where key = $1', [key])).rows[0];
      if (!cur) {
        const { rows } = await c.query(
          `insert into public.coach_memory (owner_id, key, value, provenance, confidence, consent_basis)
           values (auth.uid(), $1, $2, 'user_stated', 1, $3) returning *`,
          [key, JSON.stringify(b.value), b.consent_basis ?? 'personalization'],
        );
        return { status: 201, body: wrap(req, memOut(rows[0]), rows[0].version) };
      }
      if (expected === null) {
        throw new HttpError(409, 'conflict', 'If-Match is required to edit an existing memory', [], { current: memOut(cur) });
      }
      const { rows } = await c.query(
        `update public.coach_memory
            set value = $2, provenance = 'user_stated', confidence = 1, consent_basis = $3
          where key = $1 and version = $4 returning *`,
        [key, JSON.stringify(b.value), b.consent_basis ?? cur.consent_basis, expected],
      );
      if (!rows[0]) {
        throw new HttpError(409, 'conflict', 'Stale version', [], { current: memOut((await c.query('select * from public.coach_memory where key = $1', [key])).rows[0]) });
      }
      return { status: 200, body: wrap(req, memOut(rows[0]), rows[0].version) };
    });
    return reply.status(out.status).send(out.body);
  });

  // Deletion removes retrieval eligibility; never consent-gated.
  app.delete('/v1/me/memory/:key', async (req, reply) => {
    const { key } = parse(Params, req.params);
    const out = await mutate(req, async (c) => {
      const { rows } = await c.query('delete from public.coach_memory where key = $1 returning key', [key]);
      if (!rows[0]) throw new HttpError(404, 'not_found', 'Resource not found');
      return { status: 200, body: wrap(req, { key, deleted: true }, 0) };
    });
    return reply.status(out.status).send(out.body);
  });
}
