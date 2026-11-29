import { z } from 'zod';
import { IsoTime, Uuid } from './common.js';

export const ConsentPurpose = z.enum(['camera_local', 'voice_cloud', 'food_photo_cloud', 'video_cloud', 'coach_memory', 'personalization', 'analytics', 'trainer_share', 'wearable_sync']);

export const RecordConsent = z.object({ purpose: ConsentPurpose, granted: z.boolean(), policy_version: z.string().min(1).max(32) }).strict().openapi('RecordConsent');
export const ConsentState = z.object({ purpose: ConsentPurpose, granted: z.boolean(), policy_version: z.string(), recorded_at: IsoTime }).strict().openapi('ConsentState');

export const RequestDeletion = z.object({ confirm: z.literal('DELETE') }).strict().openapi('RequestDeletion');
export const DeletionStatus = z.object({ id: Uuid, status: z.enum(['tombstoned', 'processing', 'completed', 'failed']), requested_at: IsoTime, completed_at: IsoTime.nullable() }).strict().openapi('DeletionStatus');
