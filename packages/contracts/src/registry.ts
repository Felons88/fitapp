import { z } from 'zod';
import { OpenAPIRegistry, OpenApiGeneratorV31 } from '@asteasolutions/zod-to-openapi';
import { IdempotencyKeyHeader, IfMatchHeader, Problem, envelope } from './common.js';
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
  r.registerPath({ method: 'get', path: '/healthz', responses: { 200: { description: 'Liveness' } } });

  return new OpenApiGeneratorV31(r.definitions).generateDocument({ openapi: '3.1.0', info: { title: 'RepSense API', version: '0.1.0' } });
}
