import fs from 'node:fs';
import { load, validate, readyTasks } from './lib.mjs';

const path = new URL('../../orchestrator/ledger.json', import.meta.url);
const root = new URL('../../', import.meta.url);
const entries = load(path);
const errors = validate(entries, { specExists: (s) => fs.existsSync(new URL(s, root)) });
if (errors.length) {
  console.error(errors.join('\n'));
  process.exit(1);
}
console.log(`ledger ok: ${entries.length} entries; ready now: ${readyTasks(entries).map((e) => e.id).join(', ') || 'none'}`);
