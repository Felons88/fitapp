# Live coach screens

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Reference 01; calibration, active camera with tracking indicator, reps, entered weight, observed cues, voice/mic controls, pause/end.

## Implementation contract
Confidence replaces misleading universal form score unless validated score exists; lost tracking visible; no camera when backgrounded; manual count correction.

## Acceptance and evidence
Permission denial, low light, multiple people, voice disconnect and one-handed operation.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
