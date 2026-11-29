# Security audit — current posture

- RLS enabled AND FORCED on all public.* user tables; owner policies; test-verified isolation.
- Auth: JWKS-verified GoTrue ES256 JWTs; per-request `set local role` + claims; no service-role exposure to clients.
- Mutations: transactions + `for update` locking; Idempotency-Key (72h window) + If-Match optimistic concurrency.
- Deletion: re-auth gate (15-min iat), tombstone -> worker erasure across enumerated stores + audit row.
- Secrets: none in repo (scanner: 336 files clean); pnpm audit --prod clean. Demo JWT secret only on local Supabase.
- Web: fail-closed admin gate (404), nonce CSP, no `unsafe-inline`.
- Open items: no rate limiting yet, no audit-log UI, admin role model stub (x-admin-role header only), sandbox adapters not to ship.
