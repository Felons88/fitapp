# Test report (latest local runs)

| Suite | Count | Status | Notes |
|---|---|---|---|
| pgTAP | 31 | PASS | must run on freshly-reset DB before vitest (shared dev DB leaves fixture rows) |
| contracts | 6 | PASS | |
| api | 43 | PASS | real GoTrue+Postgres; incl. 40-way metering race |
| worker | 10 | PASS | type-scoped outbox claiming, deletion erasure |
| domain | 19 | PASS | deterministic engines |
| providers | 6 | PASS | sandbox adapters |
| flutter | 31 | PASS | + analyze clean |
| web | 13 | PASS | + build green |
| orchestrator | 15 | PASS | |

CI workflow committed but not yet observed on GitHub. No E2E/device tests exist yet.
