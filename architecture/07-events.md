# Domain events and jobs

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Transactional outbox records event_id, event_type, aggregate_id, version, occurred_at and minimal payload; worker claims lease and retries boundedly.

## Implementation contract
Events: set.confirmed, workout.completed, media.deleted, entitlement.changed, consent.revoked; dedupe consumer by event_id; dead letter with reason and replay tooling.

## Acceptance and evidence
Crash between publish and acknowledge; exactly-once effect despite at-least-once delivery.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
