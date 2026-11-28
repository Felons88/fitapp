# Onboarding screens

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Welcome → sign in → goals → experience → equipment → schedule → optional body metrics → plan preview → home; camera/mic permissions requested only when needed.

## Implementation contract
Skip optional sensitive inputs; explicit adult-only initial scope; clear validation, back and resume; no payment required for basic tracking.

## Acceptance and evidence
Test interruption at every step and screen reader flow.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
