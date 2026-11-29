import pg from 'pg';
import { parseEnv } from '@repsense/contracts';
import { buildApp } from './app.js';
import { jwksVerifier } from './auth.js';

const env = parseEnv(process.env);
const pool = new pg.Pool({ connectionString: env.DATABASE_URL, max: 10 });
const app = buildApp({
  pool,
  logLevel: env.LOG_LEVEL,
  verify: jwksVerifier({ jwksUrl: env.SUPABASE_JWKS_URL, issuer: env.SUPABASE_JWT_ISSUER, audience: env.SUPABASE_JWT_AUDIENCE }),
});

const shutdown = async () => { await app.close(); await pool.end(); process.exit(0); };
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);

await app.listen({ host: '0.0.0.0', port: Number(process.env.PORT ?? 8080) });
