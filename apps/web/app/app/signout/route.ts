import { NextResponse } from "next/server";

const SESSION_COOKIE = "session";

/**
 * Sign-out: clears the `session` cookie and redirects to the marketing home
 * page. Invoked by the account menu's plain POST form (no client JS needed).
 * 303 so the browser follows up with a GET.
 */
export async function POST(request: Request) {
  const res = NextResponse.redirect(new URL("/", request.url), 303);
  res.cookies.set(SESSION_COOKIE, "", { path: "/", httpOnly: true, sameSite: "lax", maxAge: 0 });
  return res;
}
