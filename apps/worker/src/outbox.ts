import type { Pool, PoolClient } from 'pg';

export type OutboxEvent = { event_id: string; event_type: string; aggregate_id: string; aggregate_version: number; payload: Record<string, unknown>; attempts: number };
export type Consumer = { name: string; eventType: string; handle: (e: OutboxEvent, c: PoolClient) => Promise<void> };
export type RunOptions = { batch?: number; leaseSeconds?: number; maxAttempts?: number; log?: (msg: string, extra?: object) => void };
export type RunResult = { processed: number; failed: number; deadLettered: number };

/**
 * ADR-0008: at-least-once delivery, effectively-once effects. Each consumer's side effect and its
 * `consumed_events` dedupe row commit in the same transaction, so redelivery or a crash cannot repeat it.
 */
export async function runOnce(pool: Pool, consumers: Consumer[], opts: RunOptions = {}): Promise<RunResult> {
  const { batch = 25, leaseSeconds = 30, maxAttempts = 5, log = () => undefined } = opts;
  const types = [...new Set(consumers.map((c) => c.eventType))];
  const { rows: events } = await pool.query<OutboxEvent>('select * from public.claim_outbox($1,$2,$3)', [batch, leaseSeconds, types]);
  const out: RunResult = { processed: 0, failed: 0, deadLettered: 0 };

  for (const ev of events) {
    let failure: string | undefined;
    for (const consumer of consumers.filter((c) => c.eventType === ev.event_type)) {
      try {
        await applyOnce(pool, consumer, ev);
      } catch (e) {
        failure = `${consumer.name}: ${(e as Error).name}`;
        log('consumer failed', { consumer: consumer.name, event_id: ev.event_id, attempt: ev.attempts, error: (e as Error).name });
        break;
      }
    }
    if (!failure) {
      await pool.query('update public.outbox_events set processed_at = now(), lease_until = null where event_id = $1', [ev.event_id]);
      out.processed++;
    } else if (ev.attempts >= maxAttempts) {
      await pool.query('update public.outbox_events set dead_letter_reason = $2, lease_until = null where event_id = $1', [ev.event_id, failure]);
      out.deadLettered++;
    } else {
      await pool.query("update public.outbox_events set lease_until = now() + make_interval(secs => $2) where event_id = $1", [ev.event_id, Math.min(2 ** ev.attempts, 60)]);
      out.failed++;
    }
  }
  return out;
}

async function applyOnce(pool: Pool, consumer: Consumer, ev: OutboxEvent) {
  const c = await pool.connect();
  try {
    await c.query('begin');
    const ins = await c.query('insert into public.consumed_events (consumer, event_id) values ($1,$2) on conflict do nothing', [consumer.name, ev.event_id]);
    if (ins.rowCount) await consumer.handle(ev, c);
    await c.query('commit');
  } catch (e) {
    await c.query('rollback').catch(() => undefined);
    throw e;
  } finally {
    c.release();
  }
}

/** Replay tooling: release a dead-lettered event for another delivery attempt. */
export async function replayDeadLetter(pool: Pool, eventId: string) {
  await pool.query('update public.outbox_events set dead_letter_reason = null, attempts = 0, lease_until = null where event_id = $1', [eventId]);
}
