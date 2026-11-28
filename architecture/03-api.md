# API contracts

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Canonical routes: POST /v1/workouts, PATCH /v1/workouts/{id}, POST /v1/workouts/{id}/sets, POST /v1/ai/sessions, POST /v1/media/uploads, POST /v1/video-reviews, GET /v1/progress, POST /v1/billing/webhooks/{provider}, POST /v1/privacy/deletions.

## Implementation contract
JSON UTF-8, bearer JWT except verified webhooks; Idempotency-Key on mutations; If-Match version for edits; response data/version/request_id; problem response code/message/field_errors; 401/403/404/409/422/429/503 semantics; publish OpenAPI with generated Dart client.

## Acceptance and evidence
Contract tests for missing fields, unknown enum, duplicate request and stale version; no raw provider errors.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
