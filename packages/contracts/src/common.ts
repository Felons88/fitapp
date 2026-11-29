import { z } from 'zod';
import { extendZodWithOpenApi } from '@asteasolutions/zod-to-openapi';

extendZodWithOpenApi(z);

export const Uuid = z.string().uuid();
export const IsoTime = z.string().datetime({ offset: true });
export const Version = z.number().int().nonnegative();

export const FieldError = z.object({ field: z.string(), message: z.string() }).strict();
export const Problem = z
  .object({
    code: z.enum(['unauthenticated', 'forbidden', 'not_found', 'conflict', 'validation_failed', 'rate_limited', 'unavailable', 'idempotency_mismatch', 'entitlement_required', 'quota_exceeded']),
    message: z.string(),
    request_id: z.string(),
    field_errors: z.array(FieldError).default([]),
  })
  .strict()
  .openapi('Problem');
export type Problem = z.infer<typeof Problem>;

export const envelope = <T extends z.ZodType>(data: T) =>
  z.object({ data, version: Version, request_id: z.string() }).strict();

export const IdempotencyKeyHeader = z.string().uuid().openapi({ description: 'ADR-0001: client operation id; unique per owner' });
export const IfMatchHeader = z.string().regex(/^"\d+"$/).openapi({ description: 'ADR-0001: quoted integer row version' });
