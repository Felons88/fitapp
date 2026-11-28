# System architecture

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Flutter iOS/Android client owns camera, audio and local workout state; native MediaPipe bridge emits landmarks; Supabase Postgres/Auth/Storage is canonical; TypeScript service handles AI sessions, billing and jobs; Next.js hosts web/admin.

## Implementation contract
Separate mobile, web, admin, API, workers and shared contracts in monorepo; trust only server JWT and database policies; isolate production projects and credentials.

## Acceptance and evidence
Test dependency boundaries and deploy independently; no secret in mobile bundle.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
