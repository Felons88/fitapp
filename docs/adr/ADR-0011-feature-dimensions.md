# ADR-0011: Feature implementation dimensions vs. ledger status

Status: accepted. Date: 2026-11-28.

## Context
The canonical ledger vocabulary (`specified/ready/in_progress/blocked/review/verified/released` plus our added `partial`) cannot express *which* aspect of a feature is missing: a `partial` F20 could mean "no UI" or "no sync". The master directive requires tracking per-dimension progress without replacing the status vocabulary.

## Decision
Add an OPTIONAL `dimensions` object per ledger entry with keys from this fixed set:
`spec, frontend, backend, database, security, integration, unit_tests, integration_tests, e2e_tests, accessibility, documentation, independent_review, production_ready`.
Values: `missing | partial | done | blocked:<blocker-id>`.

Rules:
- `dimensions` is advisory evidence, never a substitute for `status`/`reviewer` gates — `verified` still requires evidence + independent review.
- The validator warns (does not fail) when a feature is `partial`+ and a tracked dimension is `missing` without a blocker explaining it.
- `production_ready=done` additionally requires: no open blockers for the feature, no sandbox-only dependencies.

## Consequences
- Richer status reporting (`orchestrate.mjs status` reads dimensions when present).
- Migration is incremental: entries get dimensions as evidence accrues; absence means "untracked", not "complete".
- `partial` remains honest about *release-readiness* while dimensions describe *coverage*.
