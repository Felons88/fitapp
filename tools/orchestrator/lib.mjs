import fs from 'node:fs';

// 'partial': code exists but the feature is not a release-ready slice; does NOT satisfy dependencies.
export const STATUSES = ['specified', 'ready', 'in_progress', 'blocked', 'review', 'verified', 'released', 'partial'];
export const GATES = ['G0', 'G1', 'G2', 'G3', 'G4', 'G5', 'G6'];
const DONE = ['verified', 'released'];

export const load = (p) => JSON.parse(fs.readFileSync(p, 'utf8'));

// ADR-0011: every entry carries per-dimension status so 'partial' can't hide
// which layer is missing. Value vocab: done | partial | missing | n/a | blocked:<blocker-id>
export const DIM_VALUE = /^(done|partial|missing|n\/a|blocked:B\d+)$/;

export function validate(entries, { specExists = () => true } = {}) {
  const errors = [];
  const byId = new Map();
  for (const e of entries) {
    if (byId.has(e.id)) errors.push(`${e.id}: duplicate id`);
    byId.set(e.id, e);
  }
  for (const e of entries) {
    const err = (m) => errors.push(`${e.id}: ${m}`);
    if (!STATUSES.includes(e.status)) err(`bad status ${e.status}`);
    if (!GATES.includes(e.gate)) err(`bad gate ${e.gate}`);
    if (!e.owner) err('missing owner');
    if (!Number.isInteger(e.version)) err('missing version');
    if (e.spec && !specExists(e.spec)) err(`spec not found ${e.spec}`);
    for (const d of e.dependencies) {
      const dep = byId.get(d);
      if (!dep) err(`unknown dependency ${d}`);
      else if (dep.gate > e.gate) err(`gate ${e.gate} depends on later gate ${dep.gate} (${d})`);
    }
    if (e.status === 'blocked' && !e.blockers.length) err('blocked without blocker');
    if (['ready', 'in_progress', 'review', ...DONE].includes(e.status))
      for (const d of e.dependencies) if (byId.get(d) && !DONE.includes(byId.get(d).status)) err(`${e.status} but dependency ${d} not verified`);
    if (e.status === 'partial' && !e.evidence.length && !e.blockers.length) err('partial without evidence or blocker note');
    if (!e.dimensions || typeof e.dimensions !== 'object') err('missing dimensions');
    else for (const [k, v] of Object.entries(e.dimensions)) if (!DIM_VALUE.test(v)) err(`bad dimension ${k}=${v}`);
    if (DONE.includes(e.status)) {
      if (!e.evidence.length) err('verified without evidence');
      for (const ev of e.evidence) {
        for (const k of ['commit', 'command', 'result', 'reviewer']) if (!ev[k]) err(`evidence missing ${k}`);
        if (ev.reviewer && ev.reviewer === e.owner) err('reviewer must differ from owner');
      }
    }
  }
  const state = new Map();
  const visit = (id, path) => {
    if (state.get(id) === 2 || !byId.has(id)) return;
    if (state.get(id) === 1) return errors.push(`cycle: ${[...path, id].join(' -> ')}`);
    state.set(id, 1);
    byId.get(id).dependencies.forEach((d) => visit(d, [...path, id]));
    state.set(id, 2);
  };
  entries.forEach((e) => visit(e.id, []));
  return errors;
}

export function readyTasks(entries, now = Date.now()) {
  const done = new Set(entries.filter((e) => DONE.includes(e.status)).map((e) => e.id));
  return entries.filter(
    (e) =>
      ['specified', 'ready', 'partial'].includes(e.status) &&
      e.dependencies.every((d) => done.has(d)) &&
      (!e.lease || e.lease.expires_at <= now),
  );
}

export function lease(entries, id, agent, ttlMs, expectedVersion, now = Date.now()) {
  const e = entries.find((x) => x.id === id);
  if (!e) throw new Error(`unknown task ${id}`);
  if (e.version !== expectedVersion) throw new Error(`version conflict on ${id}: have ${e.version}, got ${expectedVersion}`);
  if (!readyTasks(entries, now).includes(e)) throw new Error(`${id} is not ready or is leased`);
  e.lease = { agent, expires_at: now + ttlMs };
  e.status = 'in_progress';
  e.attempts += 1;
  e.version += 1;
  return e;
}

export function save(path, entries) {
  fs.writeFileSync(`${path}.tmp`, JSON.stringify(entries, null, 2) + '\n');
  fs.renameSync(`${path}.tmp`, path);
}
