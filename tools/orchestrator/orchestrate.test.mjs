import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  claimTask,
  heartbeatTask,
  releaseTask,
  recoverLeases,
  detectRegressions,
  snapshotOf,
  nextTasks,
  loadLeases,
  saveLeases,
  main,
} from './orchestrate.mjs';

const mk = (id, deps = [], o = {}) => ({ id, gate: 'G1', owner: 'a', version: 1, status: 'specified', dependencies: deps, evidence: [], blockers: [], attempts: 0, lease: null, ...o });
const ev = { commit: 'abc', command: 'npm test', result: 'pass', reviewer: 'b' };
const tmp = () => fs.mkdtempSync(path.join(os.tmpdir(), 'orch-'));
const silent = { out: () => {}, err: () => {} };

test('claim: contention on an active lease fails loudly', () => {
  const leases = {};
  claimTask([mk('A')], leases, 'A', 'x', { now: 0 });
  assert.equal(leases.A.owner, 'x');
  assert.equal(leases.A.expires_at, 30 * 60 * 1000);
  assert.throws(() => claimTask([mk('A')], leases, 'A', 'y', { now: 1 }), /already leased to x/);
  // --steal on an ACTIVE lease still fails
  assert.throws(() => claimTask([mk('A')], leases, 'A', 'y', { now: 1, steal: true }), /already leased/);
});

test('claim: requires claimable status and verified deps', () => {
  assert.throws(() => claimTask([], {}, 'Z', 'x', { now: 0 }), /unknown task/);
  const l = [mk('A', ['B'], { status: 'ready' }), mk('B', [], { status: 'in_progress' })];
  assert.throws(() => claimTask(l, {}, 'A', 'x', { now: 0 }), /unverified dependencies/);
  assert.throws(() => claimTask([mk('A', [], { status: 'verified', evidence: [ev] })], {}, 'A', 'x', { now: 0 }), /not claimable/);
});

test('claim: stale lease requires --steal and writes a recovery event', () => {
  const leases = {};
  claimTask([mk('A')], leases, 'A', 'x', { ttl: 1000, now: 0 });
  assert.throws(() => claimTask([mk('A')], leases, 'A', 'y', { ttl: 1000, now: 2000 }), /stale/);
  const events = [];
  claimTask([mk('A')], leases, 'A', 'y', { ttl: 1000, now: 2000, steal: true, onRecover: (e) => events.push(e) });
  assert.equal(leases.A.owner, 'y');
  assert.equal(leases.A.leased_at, 2000);
  assert.deepEqual(events.map((e) => e.event), ['lease_stolen']);
  assert.equal(events[0].previous_owner, 'x');
});

test('heartbeat extends an active lease for its owner only', () => {
  const leases = {};
  claimTask([mk('A')], leases, 'A', 'x', { ttl: 1000, now: 0 });
  heartbeatTask(leases, 'A', 'x', { ttl: 5000, now: 500 });
  assert.equal(leases.A.expires_at, 5500);
  assert.throws(() => heartbeatTask(leases, 'A', 'y', { now: 600 }), /not y/);
  assert.throws(() => heartbeatTask({}, 'A', 'x', { now: 0 }), /no lease/);
  assert.throws(() => heartbeatTask(leases, 'A', 'x', { now: 99999 }), /stale lease/);
});

test('release frees the lease; stale release logs recovery', () => {
  const leases = {};
  claimTask([mk('A')], leases, 'A', 'x', { ttl: 1000, now: 0 });
  assert.throws(() => releaseTask(leases, 'A', 'y', { now: 1 }), /not y/);
  releaseTask(leases, 'A', 'x', { now: 1 });
  assert.equal(leases.A, undefined);
  // stale lease: anyone may release, recovery event logged
  claimTask([mk('A')], leases, 'A', 'x', { ttl: 1000, now: 0 });
  const events = [];
  releaseTask(leases, 'A', 'y', { now: 5000, onRecover: (e) => events.push(e) });
  assert.equal(leases.A, undefined);
  assert.equal(events[0].event, 'stale_lease_released');
});

test('recover expires stale leases and appends JSONL to runs/recovery.log', () => {
  const d = tmp();
  saveLeases(d, {
    A: { task: 'A', owner: 'x', leased_at: 0, expires_at: 1000 },
    B: { task: 'B', owner: 'y', leased_at: 0, expires_at: 999999 },
  });
  const rc = main(['recover'], { ledgerPath: path.join(d, 'missing.json'), platformPath: null, runsDir: d, now: 2000, ...silent });
  assert.equal(rc, 0);
  assert.deepEqual(Object.keys(loadLeases(d)), ['B']);
  const log = fs.readFileSync(path.join(d, 'recovery.log'), 'utf8').trim().split('\n').map(JSON.parse);
  assert.equal(log.length, 1);
  assert.equal(log[0].event, 'lease_expired');
  assert.equal(log[0].task, 'A');
});

// recover does not touch the ledger — point it at a file that would fail to load
test('recover works without a ledger', () => {
  const d = tmp();
  const rc = main(['recover'], { ledgerPath: path.join(d, 'nope.json'), platformPath: null, runsDir: d, ...silent });
  assert.equal(rc, 0);
});

const regressIO = (d, ledgerEntries, now = 0) => {
  fs.writeFileSync(path.join(d, 'ledger.json'), JSON.stringify(ledgerEntries));
  return { ledgerPath: path.join(d, 'ledger.json'), platformPath: null, runsDir: d, now, ...silent };
};

test('regress: backwards status or lost evidence exits 2', () => {
  const d = tmp();
  const before = [mk('A', [], { status: 'verified', evidence: [ev] }), mk('B', [], { status: 'review', evidence: [ev] })];
  assert.equal(main(['status'], regressIO(d, before)), 0); // saves baseline snapshot
  const after = [mk('A', [], { status: 'in_progress', evidence: [ev] }), mk('B', [], { status: 'specified', evidence: [ev] })];
  assert.equal(main(['regress'], regressIO(d, after)), 2);
  // lost evidence counts even when status holds
  assert.equal(main(['status'], regressIO(d, before)), 0);
  const lostEv = [mk('A', [], { status: 'verified' }), mk('B', [], { status: 'review', evidence: [ev] })];
  assert.equal(main(['regress'], regressIO(d, lostEv)), 2);
});

test('regress: forward moves and no-change exit 0 and refresh the snapshot', () => {
  const d = tmp();
  const before = [mk('A', [], { status: 'specified' }), mk('B', [], { status: 'review', evidence: [ev] })];
  assert.equal(main(['next'], regressIO(d, before)), 0); // next also snapshots
  const after = [mk('A', [], { status: 'verified', evidence: [ev] }), mk('B', [], { status: 'verified', evidence: [ev] })];
  assert.equal(main(['regress'], regressIO(d, after)), 0);
  // snapshot was refreshed: same ledger now yields no regressions again
  assert.equal(main(['regress'], regressIO(d, after)), 0);
});

test('next orders by gate then priority then dept, and hides active leases', () => {
  const entries = [
    mk('Z1', [], { gate: 'G3', owner: 'ai-agent' }),
    mk('A1', [], { gate: 'G1', owner: 'vision-agent' }),
    mk('A2', [], { gate: 'G1', owner: 'ai-agent', priority: 'P0' }),
    mk('A3', [], { gate: 'G1', owner: 'backend-agent' }),
  ];
  assert.deepEqual(nextTasks(entries).map((e) => e.id), ['A2', 'A3', 'A1', 'Z1']);
  const leases = { A2: { task: 'A2', owner: 'x', leased_at: 0, expires_at: Date.now() + 10000 } };
  assert.deepEqual(nextTasks(entries, leases).map((e) => e.id), ['A3', 'A1', 'Z1']);
});
