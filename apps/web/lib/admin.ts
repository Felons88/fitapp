import { createRemoteJWKSet, jwtVerify } from "jose";

export const ADMIN_ROLES = ["support", "content_reviewer", "billing_operator", "security_admin", "owner"] as const;
export type Verify = (token: string) => Promise<{ payload: Record<string, unknown> }>;

export function jwksVerify(jwksUrl: string, issuer: string, audience: string): Verify {
  const jwks = createRemoteJWKSet(new URL(jwksUrl));
  return (token) => jwtVerify(token, jwks, { issuer, audience, algorithms: ["ES256", "RS256"] });
}

/** Fail closed: only a verified token carrying an allow-listed admin role and an MFA (aal2) session passes. */
export async function checkAdmin(token: string | undefined, verify: Verify): Promise<{ ok: true; role: string } | { ok: false }> {
  if (!token) return { ok: false };
  try {
    const { payload } = await verify(token);
    const role = (payload.app_metadata as { admin_role?: string } | undefined)?.admin_role;
    if (!role || !(ADMIN_ROLES as readonly string[]).includes(role)) return { ok: false };
    if (payload.aal !== "aal2") return { ok: false };
    return { ok: true, role };
  } catch {
    return { ok: false };
  }
}
