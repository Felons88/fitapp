# F10 — Personalized AI coaching memory
Status: specified, not implemented. Owner: feature squad. Priority: P1. 

## Outcome and boundaries
Deliver consented profile summaries. Keep structured goals and preferences with provenance; user can inspect/edit/delete; retrieve only relevant context. User retains control over recommendations and can use manual alternatives. No implied medical diagnosis or guarantee of physical safety.

## UX and interaction contract
Reference: [approved visual concept](../references/01-live-ai-coach.png). Use canonical navigation in [design system](../design/01-system.md); reference is styling only. Entry via appropriate module; present meaningful empty, loading, ready, error, offline, permission-denied and completed states. Preserve entered data on retry; use accessible labels, reduced-motion transitions and explicit confirmation for destructive actions. Display units and data source where relevant.

## Service and persistence
Logical entities: `coach_memory, consent_events`. Apply owner or delegated-scope authorization on every read/write; catalog entities use published read policy. Operations: `GET /v1/features/f10` for scoped view; `POST /v1/features/f10/actions` with `action`, `payload`, `client_operation_id`, `expected_version`; implement domain-specific routes where defined in [API contract](../architecture/03-api.md). Validate action enum and payload against typed schema; reject unknown keys. Return canonical resource, version, request ID and permitted actions. Mutations transactional, idempotent per actor and operation. Client must not supply trusted owner, role, billing state or derived scores.

## State and failure behavior
Keep structured goals and preferences with provenance; user can inspect/edit/delete; retrieve only relevant context. Failure cases: Conflicting goals, stale memory. On invalid input return field-level 422; on conflict return current version and require reconciliation; on permission denial do not retry automatically; on transient failure use bounded backoff. Never fabricate a successful result or use unavailable AI signals as truth. Persist only necessary data and honor consent/deletion.

## AI and safety
If AI is involved, use versioned model/prompt and structured response; validate against deterministic domain rules. Low confidence means abstain or request confirmation. Voice and images are optional; no covert recording. No injury diagnosis, body-fat estimation from photographs, or coercive coaching. 

## Verification and acceptance
- Given an authorized user, when the normal flow completes, canonical state is persisted and reloads correctly.
- Deletion removes retrieval eligibility; never infer diagnosis.
- Given an unrelated user or expired entitlement, access is denied without leaking metadata; free/manual fallback remains usable when applicable.
- Given network interruption, retry does not duplicate mutation; UI explains status.
- Test screen reader, large text, reduced motion, unit switching and empty data.
- Attach unit, integration, device/E2E and security evidence to orchestrator; no completion solely from a rendered screen.

## Telemetry
Emit `f10_started`, `f10_completed`, `f10_failed` with request ID, duration, coarse error and feature version; no raw media, transcripts or health values in analytics. Monitor success, latency and abandonment by app version.
