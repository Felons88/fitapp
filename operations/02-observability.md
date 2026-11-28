# Observability

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Structured logs with request ID, feature, version and coarse error; metrics for p95 latency, queue depth, crash-free sessions, pose frame rate and AI cost.

## Implementation contract
No raw fitness values, images or transcripts in analytics; alerts with runbook and owner; trace cross-service request IDs.

## Acceptance and evidence
Synthetic failure triggers alert; verify redaction and dashboard accuracy.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
