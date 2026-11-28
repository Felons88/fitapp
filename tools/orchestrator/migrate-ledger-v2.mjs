import { load, save } from './lib.mjs';
import { fileURLToPath } from 'node:url';

const p = fileURLToPath(new URL('../../orchestrator/ledger.json', import.meta.url));
const gates = {
  G1: ['F12', 'F13', 'F14', 'F16', 'F20', 'F21', 'F22', 'F48'],
  G2: ['F01', 'F03', 'F04', 'F05', 'F06', 'F07'],
  G3: ['F02', 'F08', 'F09', 'F10', 'F11', 'F17', 'F18', 'F19', 'F47'],
  G5: ['F49', 'F50'],
};
const owners = {
  mobile: ['F12', 'F14', 'F16', 'F20', 'F36', 'F42', 'F44', 'F45'],
  vision: ['F01', 'F03', 'F04', 'F05', 'F06', 'F07', 'F15', 'F28'],
  ai: ['F02', 'F08', 'F09', 'F10', 'F11', 'F17', 'F19', 'F29', 'F31', 'F34', 'F40'],
  content: ['F13'],
  billing: ['F47'],
  backend: ['F21', 'F22', 'F23', 'F24', 'F25', 'F26', 'F27', 'F30', 'F32', 'F33', 'F35', 'F37', 'F38', 'F39', 'F41', 'F43', 'F46', 'F48', 'F49', 'F50'],
};
const find = (m, id) => Object.keys(m).find((k) => m[k].includes(id));
const entries = load(p).map((e) => {
  if (e.id === 'F02') e.dependencies = ['F12', 'F47'];
  return {
    ...e,
    gate: find(gates, e.id) ?? 'G4',
    owner: `${find(owners, e.id)}-agent`,
    version: 1,
    lease: null,
    acceptance: `${e.spec}#verification-and-acceptance`,
  };
});
save(p, entries);
