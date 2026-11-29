# RepSense AI progress report (2026-11-29)

## Test totals (all executed locally; CI workflow committed, mobile release build pending signing creds)
| Suite | Result |
|---|---|
| pgTAP (Postgres 17, RLS forced, isolation, idempotency) | 31 pass |
| contracts | 6 pass |
| api (real GoTrue + Postgres: auth, RLS, idempotency, metering, plans, privacy, nutrition, streak, progression, rest, calendar, programs, admin, journal, meals, equipment, video, voice, assessments) | ~127 pass |
| worker (dedupe, crash rollback, dead letter+replay, parallel claim, deletion, achievements, weekly reports) | 22 pass |
| domain (progression, Mifflin-St Jeor, readiness, consistency, meal planner, plan generator, rest coach, recovery, assessments) | ~44 pass |
| providers (sandbox adapters: push, email, storage, voice, vision, equipment, error reporter + live OpenFoodFacts) | 14 pass |
| flutter (widgets, services on fake-HTTP seam, rep counter, pose pipeline, generated client) | 177 pass |
| web (lib fetchers, gates, pages render) | 151 pass + `next build` green (32 pages) |
| orchestrator (ledger DAG/leases/evidence/dimensions) | 16 pass |
| pnpm audit --prod / secret scan | clean |

## Feature coverage (orchestrator/ledger.json, all 50 features have code evidence)
- Every feature `partial` with per-dimension status (ADR-0011 schema enforced by validator).
- `backend done`: all except F01 (client-side feature — backend n/a).
- `frontend done`: all except F08, F09 (voice surfaces gated on B01 creds), F27 (measurements UI), F33 (targets editor UI), F39 (wearable connect UI), F40 (recovery-plan UI).
- `database missing`: F20 only (offline journal is local-first; server-side outbox sync table pending).
- `e2e missing`: F12 (device evidence requires B10 hardware).
- `production_ready blocked`: B01 voice creds (F02/F08/F09), B02 LLM creds (F10/F11/F15/F29/F31/F34/F45), B03/B04 billing, B05 push, B07 licensed media, B09 CV validation data, B10 devices, B11 counsel, B12 hosted envs+Sentry.

## Shipped this development line (highlights)
- Full mobile app: auth (GoTrue REST + single-flight refresh), offline-first workout journal w/ durable outbox replay, train editor + rest timer, pose pipeline (estimator iface, CoachingSession cue throttle, overlay), journal/memory/reports/calendar/analytics/photos+compare/social/challenges/achievements/settings/screens, anatomy map, equipment scan confirm, video-review queue, voice shell, food scan (real Open Food Facts), meal planner, progression suggestion card.
- Web: marketing site + legal drafts, /app dashboard w/ workouts/calendar/progress/reports/nutrition/journal, /app/programs (enroll/complete/drop), /app/assessments, /app/insights (streak/recovery/readiness/PRs/suggestion), F16 plan-swap w/ If-Match, /trainer portal, admin console (users/audit/deletions).
- API: 25 route modules — auth/JWKS, RLS, idempotency+If-Match, metering, plans/workouts, routines+substitutions, programs, calendar, journal, memory, reports+worker, meals+food lookup (live OFF barcode), equipment, video, voice tools, assessments, rest, recovery, readiness, streak, progression, notifications, privacy, admin, trainer.
- Tooling: orchestrator CLI (leases, DAG, dimension validation), OpenAPI->Dart codegen (17 endpoints, 16 DTOs), security scan, migration runner.

## Honest gaps
- No feature is `verified` — everything is `partial` pending device/e2e evidence and credential-blocked integrations.
- Camera coaching gated OFF (all exercises `research`; B09 labeled-clip validation required).
- Voice/LLM paths return honest sandbox/503-style states until B01/B02 land.
- Release builds unsigned (B06); Sentry DSN absent (B12); CI committed but not observed green on GitHub.

## Blockers
`orchestrator/blockers.json` — 12 entries, all external (credentials, licensed media, validation data, devices, legal counsel, hosted envs).
