# Test report (latest local runs)

| Suite | Count | Status | Notes |
|---|---|---|---|
| pgTAP | 31 | PASS | must run on freshly-reset DB before vitest (shared dev DB leaves fixture rows) |
| contracts | 9 | PASS | incl. AI tool-call validation (write tools require confirmation) |
| api | 88 | PASS | real GoTrue+Postgres; metering race, RLS isolation, admin role gate, meal plan, analytics |
| worker | 10 | PASS | type-scoped outbox claiming, deletion erasure |
| domain | 44 | PASS | progression, nutrition, readiness, streaks, recovery map, recovery workout, meal planner, plan generator, analytics, consistency, rest coach |
| providers | 12 | PASS | sandbox adapters + live OpenFoodFacts adapter (mocked fetch) |
| flutter | 84 | PASS | + analyze clean; auth, offline sync, social, settings, photos, pose rules |
| web | 70 | PASS | + build green; marketing, privacy center, settings, app dashboard, admin console |
| orchestrator | 15 | PASS | leases, stale-lease steal, regression detection |

CI workflow committed (incl. mobile release-build job) but not yet observed on GitHub. No E2E/device tests exist yet.
