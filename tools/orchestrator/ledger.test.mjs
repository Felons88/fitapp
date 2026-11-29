import test from 'node:test';
import assert from 'node:assert/strict';
import { validate, readyTasks, lease } from './lib.mjs';

const mk = (id, deps = [], o = {}) => ({ id, gate: 'G1', owner: 'a', version: 1, status: 'specified', dependencies: deps, evidence: [], blockers: [], attempts: 0, lease: null, dimensions: {}, ...o });
const ev = { commit: 'abc', command: 'npm test', result: 'pass', reviewer: 'b' };

test('detects cycles and unknown deps', () => {
  assert.match(validate([mk('A', ['B']), mk('B', ['A'])]).join(), /cycle/);
  assert.match(validate([mk('A', ['Z'])]).join(), /unknown dependency/);
});
test('gate must not depend on later gate', () => {
  assert.match(validate([mk('A', ['B']), mk('B', [], { gate: 'G3' })]).join(), /later gate/);
});
test('verified requires evidence from a different reviewer', () => {
  assert.match(validate([mk('A', [], { status: 'verified' })]).join(), /without evidence/);
  assert.match(validate([mk('A', [], { status: 'verified', evidence: [{ ...ev, reviewer: 'a' }] })]).join(), /reviewer must differ/);
  assert.deepEqual(validate([mk('A', [], { status: 'verified', evidence: [ev] })]), []);
});
test('cannot start before dependencies verified', () => {
  assert.match(validate([mk('A'), mk('B', ['A'], { status: 'in_progress' })]).join(), /not verified/);
});
test('ready set respects dependencies and leases; lease is optimistic', () => {
  const l = [mk('A'), mk('B', ['A'])];
  assert.deepEqual(readyTasks(l).map((e) => e.id), ['A']);
  assert.throws(() => lease(l, 'A', 'x', 1000, 9), /version conflict/);
  lease(l, 'A', 'x', 1000, 1, 0);
  assert.throws(() => lease(l, 'A', 'y', 1000, 2, 10), /not ready/);
  assert.equal(l[0].status, 'in_progress');
});

test('dimensions required with controlled vocab (ADR-0011)', () => {
  assert.match(validate([mk('A', [], { dimensions: undefined })]).join(), /missing dimensions/);
  assert.match(validate([mk('A', [], { dimensions: { frontend: 'blocked:XX' } })]).join(), /bad dimension frontend=blocked:XX/);
  assert.deepEqual(validate([mk('A', [], { dimensions: { backend: 'blocked:B02' } })]), []);
});
