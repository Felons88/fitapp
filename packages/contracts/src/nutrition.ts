import { z } from 'zod';
import { IsoTime, Uuid } from './common.js';

export const NutritionInputSchema = z
  .object({
    age: z.number().int().min(13).max(110),
    sex: z.enum(['female', 'male']),
    weightKg: z.number().min(30).max(400),
    heightCm: z.number().min(120).max(250),
    activity: z.enum(['sedentary', 'light', 'moderate', 'active']),
    goal: z.enum(['maintain', 'lose', 'gain']),
    pregnantOrNursing: z.boolean().optional(),
    medicalRestriction: z.boolean().optional(),
  })
  .strict()
  .openapi('NutritionInput');

export const FoodEntry = z
  .object({ id: Uuid, local_date: z.string().regex(/^\d{4}-\d{2}-\d{2}$/), description: z.string().trim().min(1).max(160), kcal: z.number().int().min(0).max(5000).nullable().optional(), protein_g: z.number().min(0).max(500).nullable().optional(), is_estimate: z.boolean().default(false) })
  .strict()
  .openapi('FoodEntry');

export const WaterEntry = z.object({ id: Uuid, local_date: z.string().regex(/^\d{4}-\d{2}-\d{2}$/), ml: z.number().int().min(1).max(5000) }).strict().openapi('WaterEntry');

export const CheckIn = z
  .object({ id: Uuid, local_date: z.string().regex(/^\d{4}-\d{2}-\d{2}$/), sleep_hours: z.number().min(0).max(24).nullable().optional(), energy: z.number().int().min(1).max(5).nullable().optional(), soreness: z.number().int().min(1).max(5).nullable().optional(), pain_reported: z.boolean().default(false) })
  .strict()
  .openapi('CheckIn');

export const ReadinessOut = z
  .object({ status: z.enum(['unknown', 'scored']), score: z.number().optional(), label: z.enum(['low', 'moderate', 'high']).optional(), confidence: z.number(), missing: z.array(z.string()), stop_guidance: z.boolean(), explanation: z.string(), recorded_at: IsoTime })
  .strict();
