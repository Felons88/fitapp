import { NextResponse } from "next/server";
import type { NextRequest } from "next/server";
import { checkAdmin, jwksVerify } from "@/lib/admin";

const isDev = process.env.NODE_ENV !== "production";

function csp(nonce: string) {
  return [
    "default-src 'self'",
    `script-src 'self' 'nonce-${nonce}' 'strict-dynamic'${isDev ? " 'unsafe-eval'" : ""}`,
    `style-src 'self' ${isDev ? "'unsafe-inline'" : `'nonce-${nonce}'`}`,
    "img-src 'self' blob: data:",
    "font-src 'self'",
    "object-src 'none'",
    "base-uri 'self'",
    "form-action 'self'",
    "frame-ancestors 'none'",
  ].join("; ");
}

export async function proxy(request: NextRequest) {
  const nonce = Buffer.from(crypto.randomUUID()).toString("base64");
  const headers = new Headers(request.headers);
  headers.set("x-nonce", nonce);
  headers.set("Content-Security-Policy", csp(nonce));

  if (request.nextUrl.pathname.startsWith("/admin")) {
    const { SUPABASE_JWKS_URL, SUPABASE_JWT_ISSUER } = process.env;
    const token = request.cookies.get("rs_admin")?.value;
    const gate =
      SUPABASE_JWKS_URL && SUPABASE_JWT_ISSUER
        ? await checkAdmin(token, jwksVerify(SUPABASE_JWKS_URL, SUPABASE_JWT_ISSUER, "authenticated"))
        : { ok: false as const };
    if (!gate.ok) {
      return new NextResponse("Not found", { status: 404, headers: { "Content-Security-Policy": csp(nonce), "Cache-Control": "no-store" } });
    }
    headers.set("x-admin-role", gate.role);
  }

  const res = NextResponse.next({ request: { headers } });
  res.headers.set("Content-Security-Policy", csp(nonce));
  res.headers.set("X-Content-Type-Options", "nosniff");
  res.headers.set("Referrer-Policy", "strict-origin-when-cross-origin");
  res.headers.set("Permissions-Policy", "camera=(), microphone=(), geolocation=()");
  return res;
}

export const config = {
  matcher: [{ source: "/((?!_next/static|_next/image|favicon.ico).*)", missing: [{ type: "header", key: "next-router-prefetch" }] }],
};
