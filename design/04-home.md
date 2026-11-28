# Home dashboard

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Reference 02; show next planned workout, recent consistency, optional readiness and coach summary, entry points for nutrition/recovery.

## Implementation contract
Do not show fake scores for new users; primary CTA start or resume; rest day CTA check-in; skeletons and retry states.

## Acceptance and evidence
Test new user, rest day, active session, no connectivity and missing readiness.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
