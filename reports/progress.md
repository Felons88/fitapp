# RepSense AI progress report (2026-11-28, update 2)

## Test totals (all executed locally; CI workflow committed but not observed on GitHub)
| Suite | Result |
|---|---|
| pgTAP (Postgres 17, RLS/RLS-forced, isolation, idempotency) | 31 pass |
| contracts | 6 pass |
| api (real GoTrue + Postgres: auth, RLS, idempotency, metering race, plans, privacy, nutrition, streak, progression) | 35 pass |
| worker (dedupe, crash rollback, dead letter+replay, parallel claim, full deletion) | 6 pass |
| domain (progression, Mifflin-St Jeor, readiness, DST consistency) | 19 pass |
| flutter (tokens/contrast, draft, rest timer, shell, rep counter, validation gate) | 19 pass |
| web (admin gate fail-closed, build) | 5 pass + build |
| pnpm audit --prod / secret scan | clean |

## Implemented and locally verified (status `partial` in ledger)
- Platform: JWKS auth, RLS-scoped transactions, Idempotency-Key/If-Match, outbox + effectively-once consumers, deletion job with per-store evidence, metering reserve/settle (concurrency-safe), fail-closed web admin gate with CSP nonce.
- Slices: F12 (plans + workouts API/UI shell), F13 (catalog read + license-gated media schema), F17 (advisory progression), F20 (transactions only; offline journal NOT built), F21/F22/F23/F24 (progress analytics), F33/F35/F36 (nutrition targets/food/water), F38 (readiness check-ins), F42 (streaks), F47 (entitlements+metering, sandbox only), F48 (consent/export/deletion), F01/F03/F05/F06 (Dart rep counter + validation gate on synthetic traces only).

## Not implemented yet (honest gaps)
- No login/signup UI anywhere; mobile has no persistence or backend wiring (in-memory only).
- Offline journal/sync (F20 core), calendar (F18), equipment scans, wearable, friends/social, notifications, food camera/barcode, meal planner, photos, measurements, assessments, challenges, achievements, journal, trainer portal, admin center, voice coach, LLM integrations (all blocked on credentials -> blockers.json).
- Camera coaching gated OFF for every exercise (status research; needs labeled-clip validation).
- Error monitoring (Sentry) not wired (needs DSN); Android/iOS builds unverified; OpenAPI->Dart client not generated; no E2E device evidence.

## Blockers
`orchestrator/blockers.json` — 12 entries, all external (credentials, licensed media, validation data, devices, legal).
