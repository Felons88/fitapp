import { z } from 'zod';
import { OpenAPIRegistry, OpenApiGeneratorV31 } from '@asteasolutions/zod-to-openapi';
import { IdempotencyKeyHeader, IfMatchHeader, Problem, envelope } from './common.js';
import { RecordConsent, ConsentState, RequestDeletion, DeletionStatus } from './privacy.js';
import { CreatePlan, PatchPlan, Plan, ProgressSummary } from './plans.js';
import { Exercise, ExerciseQuery, EntitlementView } from './catalog.js';
import { CreateWorkout, PatchWorkout, ConfirmSet, Workout, WorkoutSet } from './workouts.js';

export function buildOpenApi() {
  const r = new OpenAPIRegistry();
  r.registerComponent('securitySchemes', 'bearer', { type: 'http', scheme: 'bearer', bearerFormat: 'JWT' });
  const err = (description: string) => ({ description, content: { 'application/json': { schema: Problem } } });
  const idem = z.object({ 'Idempotency-Key': IdempotencyKeyHeader });
  const match = z.object({ 'If-Match': IfMatchHeader });
  const security = [{ bearer: [] }];
  const std = { 401: err('Unauthenticated'), 403: err('Forbidden'), 422: err('Validation failed'), 429: err('Rate limited'), 503: err('Unavailable') };
  const id = z.object({ id: z.string().uuid() });
  const json = (schema: z.ZodType) => ({ content: { 'application/json': { schema } } });

  r.registerPath({ method: 'post', path: '/v1/workouts', security, request: { headers: idem, body: json(CreateWorkout) }, responses: { 201: { description: 'Created', ...json(envelope(Workout)) }, 409: err('Conflict'), ...std } });
  r.registerPath({ method: 'patch', path: '/v1/workouts/{id}', security, request: { params: id, headers: idem.extend(match.shape), body: json(PatchWorkout) }, responses: { 200: { description: 'Updated', ...json(envelope(Workout)) }, 404: err('Not found'), 409: err('Stale version'), ...std } });
  r.registerPath({ method: 'post', path: '/v1/workouts/{id}/sets', security, request: { params: id, headers: idem, body: json(ConfirmSet) }, responses: { 201: { description: 'Set confirmed', ...json(envelope(WorkoutSet)) }, 404: err('Not found'), 409: err('Conflict'), ...std } });
  r.registerPath({ method: 'get', path: '/v1/workouts', security, responses: { 200: { description: 'Own workouts, newest first', ...json(envelope(z.array(Workout))) }, ...std } });
  r.registerPath({ method: 'get', path: '/v1/workouts/{id}', security, request: { params: id }, responses: { 200: { description: 'Workout with sets', ...json(envelope(Workout.extend({ sets: z.array(WorkoutSet) }))) }, 404: err('Not found'), ...std } });
  r.registerPath({ method: 'get', path: '/v1/exercises', security, request: { query: ExerciseQuery }, responses: { 200: { description: 'Published exercises', ...json(envelope(z.array(Exercise))) }, ...std } });
  r.registerPath({ method: 'get', path: '/v1/me/entitlement', security, responses: { 200: { description: 'Effective tier, limits and usage', ...json(envelope(EntitlementView)) }, ...std } });
  r.registerPath({ method: 'post', path: '/v1/privacy/consents', security, request: { headers: idem, body: json(RecordConsent) }, responses: { 201: { description: 'Recorded', ...json(envelope(ConsentState)) }, ...std } });
  r.registerPath({ method: 'get', path: '/v1/privacy/consents', security, responses: { 200: { description: 'Current consent per purpose', ...json(envelope(z.array(ConsentState))) }, ...std } });
  r.registerPath({ method: 'get', path: '/v1/privacy/export', security, responses: { 200: { description: 'Authenticated export of the callers data' }, ...std } });
  r.registerPath({ method: 'post', path: '/v1/privacy/deletions', security, request: { headers: idem, body: json(RequestDeletion) }, responses: { 202: { description: 'Deletion tombstoned and queued', ...json(envelope(DeletionStatus)) }, ...std } });
  r.registerPath({ method: 'post', path: '/v1/plans', security, request: { headers: idem, body: json(CreatePlan) }, responses: { 201: { description: 'Created', ...json(envelope(Plan)) }, 409: err('Conflict'), ...std } });
  r.registerPath({ method: 'get', path: '/v1/plans', security, responses: { 200: { description: 'Own plans', ...json(envelope(z.array(Plan))) }, ...std } });
  r.registerPath({ method: 'get', path: '/v1/plans/{id}', security, request: { params: id }, responses: { 200: { description: 'Plan', ...json(envelope(Plan)) }, 404: err('Not found'), ...std } });
  r.registerPath({ method: 'patch', path: '/v1/plans/{id}', security, request: { params: id, headers: idem.extend(match.shape), body: json(PatchPlan) }, responses: { 200: { description: 'Updated', ...json(envelope(Plan)) }, 404: err('Not found'), 409: err('Stale version'), ...std } });
  r.registerPath({ method: 'get', path: '/v1/progress', security, responses: { 200: { description: 'Weekly volume and personal records', ...json(envelope(ProgressSummary)) }, ...std } });
  r.registerPath({ method: 'get', path: '/healthz', responses: { 200: { description: 'Liveness' } } });

  return new OpenApiGeneratorV31(r.definitions).generateDocument({ openapi: '3.1.0', info: { title: 'RepSense API', version: '0.1.0' } });
}
