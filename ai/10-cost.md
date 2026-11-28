# AI cost and routing

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Meter voice seconds, text tokens, image requests and review compute per user and feature; reserve quota before expensive call; reconcile actual usage afterward.

## Implementation contract
Local pose and timers remain free of inference charges; enforce configurable hard caps, rate limits and tenant budget; degrade to manual workout and local cues.

## Acceptance and evidence
Concurrent requests cannot overspend reservation; monitor cost per active subscriber and provider errors.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
