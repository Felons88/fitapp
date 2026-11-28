# Commercial rollout

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Private alpha for manual tracking and supported exercises; beta for validated camera and voice; public launch after gates.

## Implementation contract
Track activation, repeat workouts, retention, conversion, support and cost; avoid unsupported accuracy claims; A/B only non-safety UX.

## Acceptance and evidence
Review launch checklist, store listing and pricing economics before scaling.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
