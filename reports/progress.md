# RepSense AI progress report (2026-11-29)

## Test totals (all executed locally; CI workflow committed, mobile release build pending signing creds)
| Suite | Result |
|---|---|
| pgTAP (Postgres 17, RLS forced, isolation, idempotency) | 31 pass |
| contracts | 6 pass |
| api (auth/RLS/idempotency/metering/plans/privacy/nutrition/streak/progression/rest/tempo/calendar/programs/admin/journal/meals/equipment/video/voice/assessments/coach-sessions/sync/recovery-workout/wearables/e2e-routines) | 134 pass |
| worker (dedupe, crash rollback, dead letter+replay, parallel claim, deletion, achievements, weekly reports) | 22 pass |
| domain (+ tempo analysis, streak edge cases, requiredTags) | 47 pass |
| providers (sandbox adapters: push, email, storage, voice, vision, equipment, error reporter + live OpenFoodFacts) | 14 pass |
| flutter (+ assessments/recovery/measurements/wearables/voice/rest-coach/offline banner/targets editor) | 229 pass |
| web (+ tier-limits table, a11y pass) | 154 pass + `next build` green |
| orchestrator (ledger DAG/leases/evidence/dimensions) | 16 pass |
| pnpm audit --prod / secret scan | clean |

## Feature coverage (orchestrator/ledger.json, all 50 features have code evidence)
- Every feature `partial` with per-dimension status (ADR-0011 schema enforced by validator).
- **Zero `missing` dims.** `backend done` 43+ (incl. F01 pose-session storage, F20 sync journal, F06 tempo, F39 wearables, F40 recovery-workout).
- `frontend done` 34+; remaining `partial` = credential-gated (F01-F07 CV/voice, F47 billing) or scoped (F12 routine editor — in flight; F35 protein card — in flight).
- `database done` incl. F20 `sync_operations`, F01 `pose_sessions/pose_events` (migrations 0022/0023).
- `e2e done` started (F12 routine->workout->progress flow, real stack).
- Ledger `done`-claims audited: zero fakes; stale metadata + 2 blocker miscites corrected.
- Privacy export covers all owner tables (F45 security done).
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
