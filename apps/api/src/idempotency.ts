import { createHash } from 'node:crypto';
import type { PoolClient } from 'pg';
import { HttpError } from './errors.js';

export const hashRequest = (method: string, path: string, body: unknown) =>
  createHash('sha256').update(`${method}\n${path}\n${JSON.stringify(body ?? null)}`).digest('hex');

export type Replay = { status: number; body: unknown } | null;

/** Claims the key inside the caller's transaction; returns a stored response on exact replay. */
export async function claimKey(c: PoolClient, userId: string, key: string, method: string, path: string, hash: string): Promise<Replay> {
  const ins = await c.query(
    'insert into public.idempotency_keys (owner_id, key, method, path, request_hash) values ($1,$2,$3,$4,$5) on conflict do nothing returning key',
    [userId, key, method, path, hash],
  );
  if (ins.rowCount) return null;
  const { rows } = await c.query('select request_hash, status_code, response from public.idempotency_keys where owner_id = $1 and key = $2', [userId, key]);
  const row = rows[0];
  if (!row || row.request_hash !== hash) throw new HttpError(422, 'idempotency_mismatch', 'Idempotency-Key was used with a different request');
  if (row.status_code === null) throw new HttpError(409, 'conflict', 'Request with this key is still in progress');
  return { status: row.status_code, body: row.response };
}

export async function storeResponse(c: PoolClient, userId: string, key: string, status: number, body: unknown) {
  await c.query('update public.idempotency_keys set status_code = $3, response = $4 where owner_id = $1 and key = $2', [userId, key, status, JSON.stringify(body)]);
}
