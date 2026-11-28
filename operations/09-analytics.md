# Product analytics

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Events onboarding.completed, workout.started/completed, set.confirmed, pose.tracking_lost, voice.session_ended, subscription.changed; coarse properties only.

## Implementation contract
Define active user, completion, retention, conversion, AI cost per paid user; opt-out respected; no raw media or sensitive data.

## Acceptance and evidence
Validate counts against backend aggregates and consent flags.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
