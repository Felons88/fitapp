import { z } from 'zod';
import { Uuid, Version } from './common.js';

// ---- F27 body measurement tracking ----

export const DateOnly = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);

export const MeasurementKind = z.enum(['weight', 'waist', 'chest', 'hip', 'thigh', 'arm', 'neck', 'bodyfat_pct']);

/** Stored unit is server-derived from the owner's unit_system; never client-supplied. */
export const MeasurementUnit = z.enum(['kg', 'lb', 'cm', 'in', 'pct']);

export const CreateMeasurement = z
  .object({
    id: Uuid,
    measured_on: DateOnly,
    kind: MeasurementKind,
    value: z.number().positive().max(1500), // precise per-kind bounds enforced server-side (implausible input -> 422)
    notes: z.string().trim().max(500).nullable().optional(),
  })
  .strict()
  .openapi('CreateMeasurement');

export const PatchMeasurement = z
  .object({
    measured_on: DateOnly.optional(),
    value: z.number().positive().max(1500).optional(),
    notes: z.string().trim().max(500).nullable().optional(),
  })
  .strict()
  .openapi('PatchMeasurement');

export const MeasurementQuery = z
  .object({ kind: MeasurementKind.optional(), from: DateOnly.optional(), to: DateOnly.optional() })
  .strict()
  .openapi('MeasurementQuery');

export const Measurement = z
  .object({
    id: Uuid,
    owner_id: Uuid,
    measured_on: DateOnly,
    kind: MeasurementKind,
    value: z.number(),
    unit: MeasurementUnit,
    notes: z.string().nullable(),
    version: Version,
  })
  .strict()
  .openapi('Measurement');

// ---- F25 private progress photo timeline ----

export const PhotoStatus = z.enum(['pending_upload', 'uploaded']);

export const PhotoUploadIntent = z
  .object({
    id: Uuid,
    taken_on: DateOnly,
    width: z.number().int().min(1).max(20000).optional(),
    height: z.number().int().min(1).max(20000).optional(),
    caption: z.string().trim().max(200).optional(),
  })
  .strict()
  .openapi('PhotoUploadIntent');

export const CompletePhotoUpload = z
  .object({ storage_key: z.string().min(1).max(512) })
  .strict()
  .openapi('CompletePhotoUpload');

export const PatchPhoto = z.object({ caption: z.string().trim().max(200).nullable() }).strict().openapi('PatchPhoto');

export const PhotoCompareQuery = z.object({ a: Uuid, b: Uuid }).strict().openapi('PhotoCompareQuery');

export const ProgressPhoto = z
  .object({
    id: Uuid,
    owner_id: Uuid,
    taken_on: DateOnly,
    storage_key: z.string().nullable(),
    url: z.string().nullable(), // signed download URL; null under the sandbox storage adapter
    status: PhotoStatus,
    visibility: z.literal('private'),
    width: z.number().int().nullable(),
    height: z.number().int().nullable(),
    caption: z.string().nullable(),
    is_sandbox: z.boolean(),
    version: Version,
  })
  .strict()
  .openapi('ProgressPhoto');

export const PhotoCompare = z.object({ a: ProgressPhoto, b: ProgressPhoto }).strict().openapi('PhotoCompare');
