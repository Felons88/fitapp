import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { load, save, readyTasks, GATES } from './lib.mjs';

// Persistent orchestrator CLI. Ledger/platform-tasks/blockers are READ-ONLY here;
// runtime state (leases, recovery log, regression snapshot) lives in runs/.
export const LEDGER = fileURLToPath(new URL('../../orchestrator/ledger.json', import.meta.url));
export const PLATFORM_TASKS = fileURLToPath(new URL('../../orchestrator/platform-tasks.json', import.meta.url));
export const BLOCKERS = fileURLToPath(new URL('../../orchestrator/blockers.json', import.meta.url));
export const RUNS_DIR = fileURLToPath(new URL('./runs/', import.meta.url));
export const DEFAULT_TTL_MS = 30 * 60 * 1000;

const DONE = ['verified', 'released'];
const CLAIMABLE = ['specified', 'ready', 'partial'];
// Monotonic pipeline order; 'blocked' ranks like 'specified' (not progress).
const RANK = { specified: 0, blocked: 0, ready: 1, partial: 2, in_progress: 3, review: 4, verified: 5, released: 6 };

const leasesPath = (d) => path.join(d, 'leases.json');
const snapshotPath = (d) => path.join(d, 'snapshot.json');
const recoveryPath = (d) => path.join(d, 'recovery.log');

export const loadEntries = (ledgerPath = LEDGER, platformPath = PLATFORM_TASKS) => {
  const entries = load(ledgerPath);
  if (platformPath && fs.existsSync(platformPath)) entries.push(...load(platformPath));
  return entries;
};
export const loadLeases = (d) => (fs.existsSync(leasesPath(d)) ? load(leasesPath(d)) : {});
export const saveLeases = (d, leases) => {
  fs.mkdirSync(d, { recursive: true });
  save(leasesPath(d), leases);
};
export const loadSnapshot = (d) => (fs.existsSync(snapshotPath(d)) ? load(snapshotPath(d)) : null);
export const saveSnapshot = (d, entries) => {
  fs.mkdirSync(d, { recursive: true });
  save(snapshotPath(d), snapshotOf(entries));
};
export function logRecovery(d, event) {
  fs.mkdirSync(d, { recursive: true });
  fs.appendFileSync(recoveryPath(d), JSON.stringify({ ts: new Date().toISOString(), ...event }) + '\n');
}

// --- ready work -------------------------------------------------------------

const pri = (e) => {
  const m = String(e.priority ?? 'P1').match(/(\d+)/);
  return m ? +m[1] : 1;
};
const dept = (e) => e.dept ?? String(e.owner ?? '').replace(/-agent$/, '');

export function orderReady(entries) {
  return [...entries].sort(
    (a, b) =>
      GATES.indexOf(a.gate) - GATES.indexOf(b.gate) ||
      pri(a) - pri(b) ||
      String(dept(a)).localeCompare(String(dept(b))) ||
      a.id.localeCompare(b.id),
  );
}

export function nextTasks(entries, leases = {}, now = Date.now()) {
  const leased = new Set(Object.entries(leases).filter(([, l]) => l.expires_at > now).map(([id]) => id));
  return orderReady(readyTasks(entries, now).filter((e) => !leased.has(e.id)));
}

// --- leases -----------------------------------------------------------------

export function claimTask(entries, leases, id, owner, { ttl = DEFAULT_TTL_MS, now = Date.now(), steal = false, onRecover = null } = {}) {
  const e = entries.find((x) => x.id === id);
  if (!e) throw new Error(`unknown task ${id}`);
  const held = leases[id];
  if (held) {
    if (held.expires_at > now) throw new Error(`${id} already leased to ${held.owner} until ${new Date(held.expires_at).toISOString()}`);
    if (!steal)
      throw new Error(`${id} lease held by ${held.owner} is stale (expired ${new Date(held.expires_at).toISOString()}); run recover or claim with --steal`);
    onRecover?.({ event: 'lease_stolen', task: id, previous_owner: held.owner, new_owner: owner, expired_at: held.expires_at });
  }
  if (!CLAIMABLE.includes(e.status)) throw new Error(`${id} status '${e.status}' is not claimable`);
  const done = new Set(entries.filter((x) => DONE.includes(x.status)).map((x) => x.id));
  const unmet = e.dependencies.filter((d) => !done.has(d));
  if (unmet.length) throw new Error(`${id} has unverified dependencies: ${unmet.join(', ')}`);
  if (e.lease && e.lease.expires_at > now) throw new Error(`${id} has an embedded lease to ${e.lease.agent}`);
  leases[id] = { task: id, owner, leased_at: now, expires_at: now + ttl };
  return leases[id];
}

export function heartbeatTask(leases, id, owner, { ttl = DEFAULT_TTL_MS, now = Date.now() } = {}) {
  const l = leases[id];
  if (!l) throw new Error(`no lease for ${id}`);
  if (l.owner !== owner) throw new Error(`${id} leased to ${l.owner}, not ${owner}`);
  if (l.expires_at <= now) throw new Error(`${id} lease expired at ${new Date(l.expires_at).toISOString()}; cannot heartbeat a stale lease`);
  l.expires_at = now + ttl;
  return l;
}

export function releaseTask(leases, id, owner, { now = Date.now(), onRecover = null } = {}) {
  const l = leases[id];
  if (!l) throw new Error(`no lease for ${id}`);
  if (l.expires_at <= now) {
    delete leases[id];
    onRecover?.({ event: 'stale_lease_released', task: id, owner: l.owner, expired_at: l.expires_at, released_by: owner });
    return;
  }
  if (l.owner !== owner) throw new Error(`${id} leased to ${l.owner}, not ${owner}`);
  delete leases[id];
}

export function recoverLeases(leases, { now = Date.now(), onRecover = null } = {}) {
  const expired = [];
  for (const [id, l] of Object.entries(leases)) {
    if (l.expires_at <= now) {
      expired.push(id);
      delete leases[id];
      onRecover?.({ event: 'lease_expired', task: id, owner: l.owner, leased_at: l.leased_at, expired_at: l.expires_at });
    }
  }
  return expired;
}

// --- regression detection ---------------------------------------------------

export const snapshotOf = (entries) =>
  entries.map((e) => ({ id: e.id, status: e.status, version: e.version, evidence: e.evidence ?? [] }));

export function detectRegressions(snapshot, entries) {
  const cur = new Map(entries.map((e) => [e.id, e]));
  const out = [];
  for (const s of snapshot) {
    const c = cur.get(s.id);
    if (!c) {
      out.push(`${s.id}: entry removed (was ${s.status})`);
      continue;
    }
    if ((RANK[c.status] ?? -1) < (RANK[s.status] ?? -1)) out.push(`${s.id}: status moved backwards ${s.status} -> ${c.status}`);
    const have = new Set((c.evidence ?? []).map((x) => JSON.stringify(x)));
    const lost = (s.evidence ?? []).filter((x) => !have.has(JSON.stringify(x)));
    if (lost.length) out.push(`${s.id}: lost ${lost.length} evidence ${lost.length === 1 ? 'entry' : 'entries'}`);
  }
  return out;
}

// --- status report ----------------------------------------------------------

export function statusMarkdown(entries, blockers, leases, now = Date.now()) {
  const L = [`# Orchestrator status`, ``, `_generated ${new Date(now).toISOString()}_`, ``];
  const counts = new Map();
  for (const e of entries) counts.set(e.status, (counts.get(e.status) ?? 0) + 1);
  L.push(`## Status counts`, ``);
  for (const [s, n] of [...counts.entries()].sort()) L.push(`- ${s}: ${n}`);
  L.push(``, `## Ready now`, ``);
  const ready = nextTasks(entries, leases, now);
  if (!ready.length) L.push(`- none`);
  for (const e of ready) L.push(`- ${e.id} [${e.gate} | ${e.priority ?? 'P1'} | ${dept(e)} | ${e.status}] ${e.title ?? ''}`.trimEnd());
  const open = blockers.filter((b) => b.status === 'open');
  L.push(``, `## Open blockers`, ``);
  if (!open.length) L.push(`- none`);
  const byKind = new Map();
  for (const b of open) {
    if (!byKind.has(b.kind)) byKind.set(b.kind, []);
    byKind.get(b.kind).push(b);
  }
  for (const [kind, list] of [...byKind.entries()].sort()) {
    L.push(`### ${kind} (${list.length})`);
    for (const b of list) L.push(`- ${b.id} ${b.name} — blocks: ${[b.blocks].flat().join(', ')}`);
  }
  L.push(``, `## Gate progress`, ``);
  for (const g of GATES) {
    const all = entries.filter((e) => e.gate === g);
    if (!all.length) continue;
    const doneN = all.filter((e) => DONE.includes(e.status)).length;
    L.push(`- ${g}: ${doneN}/${all.length} verified`);
  }
  return L.join('\n');
}

// --- CLI --------------------------------------------------------------------

const parseTtl = (v) => {
  const m = String(v).match(/^(\d+(?:\.\d+)?)(ms|s|m|h)?$/);
  if (!m) throw new Error(`bad --ttl '${v}' (use e.g. 30, 30m, 90s, 5000ms)`);
  const n = +m[1];
  return n * { ms: 1, s: 1000, m: 60000, h: 3600000 }[m[2] ?? 'm'];
};

const usage = `usage: node orchestrate.mjs <command>
  next                          list ready tasks (deps verified; gate, P0>P1, dept order)
  claim <id> --owner <o> [--ttl 30m] [--steal]
  heartbeat <id> --owner <o> [--ttl 30m]
  release <id> --owner <o>
  recover                       expire stale leases, log to runs/recovery.log
  status                        markdown summary (counts, ready, blockers, gates)
  regress                       diff ledger vs runs/snapshot.json (exit 2 on regression)`;

export function main(argv, { ledgerPath = LEDGER, platformPath = PLATFORM_TASKS, blockersPath = BLOCKERS, runsDir = RUNS_DIR, now = Date.now(), out = console.log, err = console.error } = {}) {
  const [cmd, ...rest] = argv;
  const flags = { steal: false };
  const pos = [];
  for (let i = 0; i < rest.length; i++) {
    if (rest[i] === '--steal') flags.steal = true;
    else if (rest[i] === '--owner') flags.owner = rest[++i];
    else if (rest[i] === '--ttl') flags.ttl = parseTtl(rest[++i]);
    else pos.push(rest[i]);
  }
  const needOwner = () => {
    if (!flags.owner) throw new Error(`--owner required`);
    return flags.owner;
  };
  const onRecover = (ev) => logRecovery(runsDir, ev);
  try {
    if (cmd === 'next') {
      const entries = loadEntries(ledgerPath, platformPath);
      const ready = nextTasks(entries, loadLeases(runsDir), now);
      out(ready.length ? ready.map((e) => `${e.id}  ${e.gate}  ${e.priority ?? 'P1'}  ${dept(e)}  ${e.status}  ${e.title ?? ''}`.trimEnd()).join('\n') : 'no ready tasks');
      saveSnapshot(runsDir, entries);
      return 0;
    }
    if (cmd === 'status') {
      const entries = loadEntries(ledgerPath, platformPath);
      const blockers = fs.existsSync(blockersPath) ? load(blockersPath) : [];
      out(statusMarkdown(entries, blockers, loadLeases(runsDir), now));
      saveSnapshot(runsDir, entries);
      return 0;
    }
    if (cmd === 'regress') {
      const entries = loadEntries(ledgerPath, platformPath);
      const snap = loadSnapshot(runsDir);
      if (!snap) {
        saveSnapshot(runsDir, entries);
        out(`no baseline snapshot; saved ${entries.length} entries to runs/snapshot.json`);
        return 0;
      }
      const bad = detectRegressions(snap, entries);
      if (bad.length) out(`regression detected:\n${bad.map((r) => `- ${r}`).join('\n')}`);
      else out(`no regressions vs snapshot (${snap.length} entries)`);
      saveSnapshot(runsDir, entries);
      return bad.length ? 2 : 0;
    }
    if (cmd === 'claim') {
      const id = pos[0];
      if (!id) throw new Error('claim requires a task id');
      const leases = loadLeases(runsDir);
      const l = claimTask(loadEntries(ledgerPath, platformPath), leases, id, needOwner(), { ttl: flags.ttl ?? DEFAULT_TTL_MS, now, steal: flags.steal, onRecover });
      saveLeases(runsDir, leases);
      out(`claimed ${id} for ${l.owner} until ${new Date(l.expires_at).toISOString()}`);
      return 0;
    }
    if (cmd === 'heartbeat') {
      const id = pos[0];
      if (!id) throw new Error('heartbeat requires a task id');
      const leases = loadLeases(runsDir);
      const l = heartbeatTask(leases, id, needOwner(), { ttl: flags.ttl ?? DEFAULT_TTL_MS, now });
      saveLeases(runsDir, leases);
      out(`heartbeat ${id}: lease extended to ${new Date(l.expires_at).toISOString()}`);
      return 0;
    }
    if (cmd === 'release') {
      const id = pos[0];
      if (!id) throw new Error('release requires a task id');
      const leases = loadLeases(runsDir);
      releaseTask(leases, id, needOwner(), { now, onRecover });
      saveLeases(runsDir, leases);
      out(`released ${id}`);
      return 0;
    }
    if (cmd === 'recover') {
      const leases = loadLeases(runsDir);
      const expired = recoverLeases(leases, { now, onRecover });
      saveLeases(runsDir, leases);
      out(expired.length ? `expired ${expired.length} stale lease(s): ${expired.join(', ')}` : 'no stale leases');
      return 0;
    }
    err(usage);
    return cmd ? 1 : 0;
  } catch (e) {
    err(`error: ${e.message}`);
    return 1;
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  process.exit(main(process.argv.slice(2)));
}
