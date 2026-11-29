import { z } from 'zod';

const base = z.object({
  APP_ENV: z.enum(['dev', 'staging', 'prod', 'test']),
  LOG_LEVEL: z.enum(['debug', 'info', 'warn', 'error']).default('info'),
  SUPABASE_URL: z.string().url(),
  SUPABASE_JWT_ISSUER: z.string().url(),
  SUPABASE_JWT_AUDIENCE: z.string().min(1).default('authenticated'),
  SUPABASE_JWKS_URL: z.string().url(),
  DATABASE_URL: z.string().min(1),
  SENTRY_DSN: z.string().url().optional(),
});

const providerKeys = {
  OPENAI_API_KEY: z.string().min(1).optional(),
  OPENROUTER_API_KEY: z.string().min(1).optional(),
  REVENUECAT_WEBHOOK_SECRET: z.string().min(1).optional(),
  STRIPE_WEBHOOK_SECRET: z.string().min(1).optional(),
  FCM_SERVICE_ACCOUNT_JSON: z.string().min(1).optional(),
};

export const ServerEnv = base.extend(providerKeys);
export type ServerEnv = z.infer<typeof ServerEnv>;

export type ProviderId = 'openai' | 'openrouter' | 'revenuecat' | 'stripe' | 'fcm';
export const PROVIDER_ENV: Record<ProviderId, keyof typeof providerKeys> = {
  openai: 'OPENAI_API_KEY',
  openrouter: 'OPENROUTER_API_KEY',
  revenuecat: 'REVENUECAT_WEBHOOK_SECRET',
  stripe: 'STRIPE_WEBHOOK_SECRET',
  fcm: 'FCM_SERVICE_ACCOUNT_JSON',
};

/** Fail closed at startup: invalid or missing required config throws. */
export function parseEnv(raw: Record<string, string | undefined>): ServerEnv {
  const r = ServerEnv.safeParse(raw);
  if (!r.success) throw new Error(`Invalid environment: ${r.error.issues.map((i) => i.path.join('.')).join(', ')}`);
  if (r.data.APP_ENV === 'prod' && !r.data.SENTRY_DSN) throw new Error('Invalid environment: SENTRY_DSN required in prod');
  return r.data;
}

/** A provider is live only when its key exists; otherwise callers must use the labeled sandbox adapter. */
export const providerConfigured = (env: ServerEnv, p: ProviderId): boolean => Boolean(env[PROVIDER_ENV[p]]);
