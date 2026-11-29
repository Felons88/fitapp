import pg from 'pg';
import pino from 'pino';
import { parseEnv } from '@repsense/contracts';
import { achievementConsumers } from './achievements.js';
import { deletionConsumer } from './deletion.js';
import { runOnce } from './outbox.js';

const env = parseEnv(process.env);
const log = pino({ level: env.LOG_LEVEL });
const pool = new pg.Pool({ connectionString: env.DATABASE_URL, max: 4 });
const consumers = [deletionConsumer(), ...achievementConsumers];

let stop = false;
for (const s of ['SIGINT', 'SIGTERM']) process.on(s, () => { stop = true; });

while (!stop) {
  const r = await runOnce(pool, consumers, { log: (m, x) => log.warn(x, m) });
  if (r.processed + r.failed + r.deadLettered === 0) await new Promise((res) => setTimeout(res, 1000));
  else log.info(r, 'outbox batch');
}
await pool.end();
