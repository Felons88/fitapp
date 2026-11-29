# Specification package audit

Automated checks passed: 121 Markdown files, exactly 50 feature specifications, 50 ledger entries, acyclic feature dependencies, all relative Markdown links resolved, six original PNGs decoded successfully. All ledger entries are specified with no fabricated implementation evidence.

## Reconciliations applied
- Standardized inconsistent bottom navigation across mockups.
- Replaced unconditional form scores with confidence-aware observations unless validated.
- Separated local pose processing from optional cloud voice/media.
- Added manual/offline alternatives, server entitlement enforcement, deletion of derived data, AI abstention and release gates.

## Remaining gaps / implementation prerequisites
- This is a specification package, not executable source. SQL migrations, exact OpenAPI schemas, per-exercise calibrated thresholds, provider credentials and real device evidence must be produced during implementation.
- Six existing visual references are included; other screens have written UX contracts, not individually rendered mockups.
- Provider API versions, pricing, app store rules, licensing and legal obligations have not been independently verified in this package; verify before integration/release.
- Performance targets and pricing are proposals, not measured or validated results. Qualified exercise review, representative datasets and safety evaluation required.
- Feature documents share baseline patterns intentionally; domain-specific implementation details and typed contracts must be refined in engineering review.

## Audit scope
Structural checks and specification consistency review only; no application runtime, penetration test, external provider verification or medical/legal certification performed.

## Re-audit 2026-11-28 (implementation start)
Verified by script: manifest hashes match; 50 unique ledger entries; dependency graph acyclic (depth 5); no P0 depends on a P1.

Resolved by ADR (see docs/adr): idempotency/versioning scheme (0001), generic vs typed routes (0002), F02 camera dependency and missing entitlement dependency (0003), multi-owner tables (0004), telemetry naming (0005), server-side pose gap (0006), stack and test strategy (0007), delivery semantics (0008), gate assignment, F18/F21/F47 gate moves and platform tasks (0009).

Still open: per-exercise thresholds and datasets; Elite/free tier limits; F35 consumes food entries owned by F33's domain (needs data-ownership matrix, task P02); F46 has no dependency on F43 although challenges may be social; no reference renders for onboarding, nutrition, recovery, voice; legal/provider/store verification; macOS and physical-device evidence unavailable on this machine; Docker daemon and pnpm unavailable at time of audit.

MANIFEST.sha256 records the original package only; files changed after import (ledger.json, AUDIT.md) intentionally differ.

## Re-audit 2026-11-29 (implementation state)
All 50 features have code evidence; ledger status `partial` across the board with per-dimension tracking (ADR-0011) enforced by `tools/orchestrator/validate.mjs` (16 tests, green).

Resolved since last audit: ADR-0011 (dimension tracking); Elite/free tier limits seeded in `tier_limits` (mirrored on /pricing); F46↔F43 social dependency satisfied by shared tables; onboarding/nutrition/recovery/voice reference renders now exist as implemented screens.

Still open: per-exercise CV thresholds + labeled datasets (B09); physical-device and macOS build evidence (B10); provider credentials B01–B05, B08, B12; legal/store review (B11); F20 server-side sync table; F12 e2e.
