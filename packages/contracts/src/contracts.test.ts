import { randomUUID } from 'node:crypto';
import { describe, it, expect } from 'vitest';
import { ConfirmSet, CreateWorkout, PatchWorkout, parseEnv, remaining, DEFAULT_MONTHLY_LIMITS, buildOpenApi, providerConfigured, validateToolCall } from './index.js';

const id = '3f2b8c1e-6d1a-4a63-9a1e-0b6d3d2f4c11';
const t = '2026-01-01T00:00:00Z';
const goodEnv = { APP_ENV: 'dev', SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_JWT_ISSUER: 'http://127.0.0.1:54321/auth/v1', SUPABASE_JWKS_URL: 'http://127.0.0.1:54321/auth/v1/.well-known/jwks.json', DATABASE_URL: 'postgres://x' };
const set = { id, exercise_id: id, set_index: 0, reps: 5, weight: 10, unit: 'kg', source: 'manual', performed_at: t };

describe('schemas', () => {
  it('rejects unknown keys (no client-supplied owner)', () => {
    expect(CreateWorkout.safeParse({ id, title: 'A', started_at: t, owner_id: id }).success).toBe(false);
  });
  it('rejects empty patch and bad set values', () => {
    expect(PatchWorkout.safeParse({}).success).toBe(false);
    expect(ConfirmSet.safeParse({ ...set, reps: -1 }).success).toBe(false);
    expect(ConfirmSet.safeParse({ ...set, unit: 'stone' }).success).toBe(false);
    expect(ConfirmSet.safeParse(set).success).toBe(true);
  });
});
describe('env', () => {
  it('fails closed on missing config', () => {
    expect(() => parseEnv({})).toThrow(/Invalid environment/);
  });
  it('requires Sentry in prod; provider keys optional', () => {
    expect(() => parseEnv({ ...goodEnv, APP_ENV: 'prod' })).toThrow(/SENTRY_DSN/);
    expect(providerConfigured(parseEnv(goodEnv), 'openai')).toBe(false);
  });
});
describe('entitlements', () => {
  it('never goes negative and respects overrides', () => {
    expect(remaining('free', 'voice_seconds', 10)).toBe(0);
    expect(remaining('pro', 'coach_text_turns', 100)).toBe(DEFAULT_MONTHLY_LIMITS.pro.coach_text_turns! - 100);
    expect(remaining('pro', 'coach_text_turns', 100, { coach_text_turns: 150 })).toBe(50);
  });
});
describe('openapi', () => {
  it('documents idempotency and if-match headers on mutations', () => {
    const doc = buildOpenApi();
    const s = JSON.stringify(doc);
    expect(s).toContain('Idempotency-Key');
    expect(s).toContain('If-Match');
    expect(Object.keys(doc.paths ?? {})).toContain('/v1/workouts/{id}/sets');
  });
});

describe('AI tool contracts (F02/F09)', () => {
  it('valid write tool call parses and requires confirmation', () => {
    const r = validateToolCall({ tool: 'log_set', args: { exercise_id: randomUUID(), set_index: 0, reps: 10, weight: 60, unit: 'kg', rpe: 7 } });
    expect(r.ok).toBe(true);
    if (r.ok) expect(r.requiresConfirmation).toBe(true);
  });
  it('read tools never require confirmation', () => {
    const r = validateToolCall({ tool: 'read_history', args: {} });
    expect(r.ok).toBe(true);
    if (r.ok) expect(r.requiresConfirmation).toBe(false);
  });
  it('malformed write args are rejected with field errors', () => {
    const r = validateToolCall({ tool: 'log_set', args: { reps: 'lots' } });
    expect(r.ok).toBe(false);
  });
});
