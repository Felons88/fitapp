# Deployment guide (draft — staging first)

## Prerequisites
- Supabase project (hosted) or self-hosted Postgres 17 + GoTrue + storage.
- `supabase link --project-ref <ref>`; apply migrations: `supabase db push`.
- Env (API/worker): DATABASE_URL, SUPABASE_URL, SUPABASE_JWT_ISSUER, JWKS_URL, ANON/SECRET keys, OPENAI_API_KEY, OPENROUTER_API_KEY, REVENUECAT_WEBHOOK_SECRET, STRIPE_WEBHOOK_SECRET, SENTRY_DSN, RESEND key — see reports/REQUIRED_CREDENTIALS.md.
- Web: NEXT_PUBLIC_API_URL, API_URL (server-side), session cookie name `session`.
- Mobile: build-time const SUPABASE_URL/ANON_KEY + API_URL.

## Order
1. `supabase db push` (migrations are ordered; verify `supabase test db` green on a staging branch first).
2. Deploy API + worker (Docker or Node 24 host): `pnpm --filter @repsense/api build && node apps/api/dist/main.js`, worker same. Worker needs DATABASE_URL only.
3. Seed: exercises catalog (licensed media required — see blocker B09), tier_limits already seeded.
4. Web: `pnpm --filter @repsense/web build`, deploy behind HTTPS; proxy CSP requires HTTPS in prod.
5. Mobile: `flutter build apk --release` / appbundle; iOS requires macOS host (blocker).
6. Point GoTrue site URL + redirect URLs at the app deep links.

## Rollback
- DB migrations are append-only; rollback = forward-fix migration.
- Worker is stateless; API behind the same JWT issuer, rollback by container tag.
- NEVER roll back a migration that deleted data without a restore plan (backups: PITR on Supabase).

## Verification checklist post-deploy
- `GET /health` API ok; JWKS fetch ok; `supabase test db` on staging; create user -> workout -> set -> progress read-back; deletion request -> tombstone -> worker completes; export returns JSON; web /settings/privacy works with a real session cookie; smoke one idempotent retry.
