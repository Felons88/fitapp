# Motion and interaction states

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Use 150–250ms simple transitions, 100–150ms press feedback; native back gestures; skeleton only while loading; avoid autoplay videos.

## Implementation contract
Respect reduced motion; persistent state when navigating; show retryable error with request ID; no duplicate toasts.

## Acceptance and evidence
Frame timing, route disposal, text overflow and slow network tests.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
