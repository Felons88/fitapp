# Service objectives

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Proposed targets: API 99.9% monthly availability, p95 read <500ms excluding AI; local rep event <250ms on supported devices; voice response p95 <2.5s under supported network.

## Implementation contract
Measure from staging then production; budget errors; degrade gracefully; exclude client offline from API availability but measure separately.

## Acceptance and evidence
Load tests and device benchmarks; no marketing claim before measurement.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
