// ADR-0011: backfill multi-dimension status on every feature. Values reflect
// evidence actually in the ledger, not aspiration. Vocab: done|partial|missing|n/a|blocked:<id>
import { load, save } from './lib.mjs';
import { fileURLToPath } from 'node:url';

const p = fileURLToPath(new URL('../../orchestrator/ledger.json', import.meta.url));
const DIMS = {
  F02: { backend: 'partial', frontend: 'missing', unit_tests: 'done', integration: 'blocked:B01', production_ready: 'blocked:B01' },
  F03: { frontend: 'partial', backend: 'n/a', unit_tests: 'done', production_ready: 'blocked:B09' },
  F04: { frontend: 'partial', backend: 'n/a', unit_tests: 'done', production_ready: 'blocked:B09' },
  F05: { frontend: 'partial', backend: 'n/a', unit_tests: 'done', production_ready: 'blocked:B09' },
  F07: { frontend: 'partial', backend: 'n/a', unit_tests: 'done', production_ready: 'blocked:B09' },
  F08: { backend: 'partial', frontend: 'missing', unit_tests: 'done', integration: 'blocked:B01', production_ready: 'blocked:B01' },
  F09: { backend: 'partial', frontend: 'missing', unit_tests: 'done', integration: 'blocked:B01', production_ready: 'blocked:B01' },
  F10: { backend: 'done', database: 'done', frontend: 'done', security: 'done', unit_tests: 'done', integration_tests: 'done', production_ready: 'blocked:B02' },
  F14: { backend: 'done', database: 'done', frontend: 'missing', unit_tests: 'done', integration_tests: 'done', production_ready: 'blocked:B07' },
  F15: { backend: 'done', database: 'done', frontend: 'missing', unit_tests: 'done', integration_tests: 'done', integration: 'partial', production_ready: 'blocked:B02' },
  F16: { backend: 'done', database: 'done', frontend: 'missing', unit_tests: 'done', integration_tests: 'done', production_ready: 'blocked:B07' },
  F17: { backend: 'partial', frontend: 'missing', unit_tests: 'done' },
  F19: { backend: 'done', database: 'done', frontend: 'missing', unit_tests: 'done', integration_tests: 'done' },
  F22: { backend: 'partial', frontend: 'missing', unit_tests: 'partial' },
  F23: { backend: 'done', frontend: 'done', unit_tests: 'done', integration_tests: 'done' },
  F24: { backend: 'done', frontend: 'done', unit_tests: 'done', integration_tests: 'done' },
  F26: { backend: 'done', database: 'done', frontend: 'done', security: 'done', unit_tests: 'done', integration_tests: 'done', integration: 'blocked:B12' },
  F28: { backend: 'done', database: 'done', frontend: 'missing', unit_tests: 'done', integration_tests: 'done', integration: 'partial', production_ready: 'blocked:B09' },
  F29: { backend: 'done', database: 'done', frontend: 'done', unit_tests: 'done', integration_tests: 'done', production_ready: 'blocked:B02' },
  F30: { backend: 'done', frontend: 'missing', unit_tests: 'done' },
  F31: { backend: 'partial', frontend: 'missing', unit_tests: 'done', integration: 'blocked:B02', production_ready: 'blocked:B08' },
  F32: { backend: 'done', frontend: 'missing', unit_tests: 'done', integration: 'partial', production_ready: 'blocked:B08' },
  F35: { backend: 'done', database: 'done', frontend: 'partial', unit_tests: 'done', integration_tests: 'done', production_ready: 'blocked:B08' },
  F38: { backend: 'done', database: 'done', frontend: 'missing', unit_tests: 'done', integration_tests: 'done' },
  F39: { backend: 'partial', frontend: 'missing', unit_tests: 'done', integration: 'blocked:B10' },
  F42: { backend: 'partial', frontend: 'missing', unit_tests: 'partial' },
  F45: { backend: 'done', database: 'done', frontend: 'done', security: 'partial', unit_tests: 'done', integration_tests: 'done', production_ready: 'blocked:B02' },
};
const entries = load(p).map((e) => (DIMS[e.id] ? { ...e, dimensions: DIMS[e.id] } : e));
save(p, entries);
console.log(`backfilled ${Object.keys(DIMS).length} entries`);
