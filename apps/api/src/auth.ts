import { createRemoteJWKSet, jwtVerify } from 'jose';

export type Verifier = (token: string) => Promise<{ userId: string; iat?: number }>;

/** Verifies issuer, audience, expiry and signature against the project JWKS. */
export function jwksVerifier(opts: { jwksUrl: string; issuer: string; audience: string }): Verifier {
  const jwks = createRemoteJWKSet(new URL(opts.jwksUrl));
  return async (token) => {
    const { payload } = await jwtVerify(token, jwks, { issuer: opts.issuer, audience: opts.audience, algorithms: ['ES256', 'RS256'] });
    if (!payload.sub || payload.role !== 'authenticated') throw new Error('not an authenticated user token');
    return { userId: payload.sub, iat: payload.iat };
  };
}
