import { z } from 'zod';
import { IsoTime, Version } from './common.js';

// ---- F10 personalized AI coaching memory ----

export const MemoryKey = z.string().regex(/^[a-z][a-z0-9_]{0,63}$/);
export const MemoryProvenance = z.enum(['user_stated', 'ai_inferred', 'system_derived']);
/** 'personalization' means the memory may serve every purpose; other values restrict it to that purpose. */
export const MemoryPurpose = z.enum(['personalization', 'coaching', 'reports', 'nutrition']);
export const MemoryContextPurpose = z.enum(['coaching', 'reports', 'nutrition']);

export const UpsertMemory = z
  .object({ value: z.unknown(), consent_basis: MemoryPurpose.optional() })
  .strict()
  .openapi('UpsertMemory');

export const MemoryEntry = z
  .object({
    key: MemoryKey,
    value: z.unknown(),
    provenance: MemoryProvenance,
    confidence: z.number().min(0).max(1),
    /** true when provenance is ai_inferred — never trust as fact without user confirmation. */
    provisional: z.boolean(),
    consent_basis: MemoryPurpose,
    updated_at: IsoTime,
    version: Version,
  })
  .strict()
  .openapi('MemoryEntry');

export const MemoryContextQuery = z.object({ purpose: MemoryContextPurpose.default('coaching') }).strict();

export const MemoryContext = z
  .object({ purpose: MemoryContextPurpose, memories: z.array(MemoryEntry) })
  .strict()
  .openapi('MemoryContext');
