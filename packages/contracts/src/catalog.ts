import { z } from 'zod';
import { Uuid } from './common.js';
import { Tier, Meter } from './entitlements.js';

export const Exercise = z
  .object({
    id: Uuid, slug: z.string(), name: z.string(), pattern: z.string(), equipment: z.array(z.string()),
    difficulty: z.enum(['beginner', 'intermediate', 'advanced']), instructions: z.string(),
    camera_tracking_status: z.enum(['unsupported', 'research', 'validated']),
    muscles: z.array(z.object({ muscle: z.string(), role: z.enum(['primary', 'secondary']) }).strict()),
  })
  .strict()
  .openapi('Exercise');

export const ExerciseQuery = z.object({ q: z.string().trim().max(60).optional(), equipment: z.string().max(40).optional(), difficulty: z.enum(['beginner', 'intermediate', 'advanced']).optional(), limit: z.coerce.number().int().min(1).max(100).default(50) }).strict();

export const EntitlementView = z
  .object({ tier: Tier, source: z.string(), expires_at: z.string().nullable(), limits: z.record(Meter, z.number()), used: z.record(Meter, z.number()), period: z.string() })
  .strict()
  .openapi('EntitlementView');
