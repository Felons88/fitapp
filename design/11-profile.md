# Profile and settings screens

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Reference 04; account, goal, schedule, equipment, preferences, notifications, devices, billing, privacy and support.

## Implementation contract
Destructive deletion isolated behind confirmation and reauth; OS permissions link to settings; show actual subscription state.

## Acceptance and evidence
Test account switch, revoked consent, purchase restore and delete request.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
