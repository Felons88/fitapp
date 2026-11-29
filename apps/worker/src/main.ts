import pg from 'pg';
import pino from 'pino';
import { parseEnv } from '@repsense/contracts';
import { SandboxPush, SandboxStorage } from '@repsense/providers';
import { achievementConsumers } from './achievements.js';
import { deletionConsumer } from './deletion.js';
import { runOnce } from './outbox.js';
import { generateWeeklyReports, weeklyReportConsumers } from './weekly-report.js';
import { dispatchDue, notificationConsumers } from './notifications.js';

const env = parseEnv(process.env);
const log = pino({ level: env.LOG_LEVEL });
const pool = new pg.Pool({ connectionString: env.DATABASE_URL, max: 4 });
// SANDBOX media purge adapter until storage credentials land (blockers.json) — never claims real delivery.
const mediaPurger = new SandboxStorage();
// SANDBOX push adapter until FCM/APNs credentials land (blockers.json) - never claims real delivery.
const pusher = new SandboxPush();
const consumers = [deletionConsumer({ purgeOwner: async (o) => { const r = await mediaPurger.purgeOwner(`${o}/`); return { objects: r.objects, note: 'sandbox storage adapter' }; } }), ...achievementConsumers, ...notificationConsumers(pool, pusher), ...weeklyReportConsumers];

let stop = false;
for (const s of ['SIGINT', 'SIGTERM']) process.on(s, () => { stop = true; });

// F29: weekly report generation runs at most once an hour inside the worker loop.
let lastWeekly = 0;
while (!stop) {
  if (Date.now() - lastWeekly > 3600e3) {
    lastWeekly = Date.now();
    const w = await generateWeeklyReports(pool);
    if (w.generated > 0) log.info(w, 'weekly reports generated');
  }
  const r = await runOnce(pool, consumers, { log: (m, x) => log.warn(x, m) });
  const d = await dispatchDue(pool, pusher, { log: (m, x) => log.warn(x, m) });
  if (d.sent + d.failed + d.skipped_pref + d.skipped_quiet > 0) log.info(d, 'notification dispatch');
  if (r.processed + r.failed + r.deadLettered === 0) await new Promise((res) => setTimeout(res, 1000));
  else log.info(r, 'outbox batch');
}
await pool.end();
