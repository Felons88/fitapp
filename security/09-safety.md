# Fitness safety policy

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Educational coaching only; do not diagnose, guarantee safe form or prescribe rehab; reported pain stops affected exercise; urgent symptoms advise urgent care/emergency services as appropriate.

## Implementation contract
Avoid pressure, unsafe load progression, restrictive nutrition or body shaming; initial adult audience; user can pause/skip at any time.

## Acceptance and evidence
Test pain, dizziness, low confidence, minors, extreme diet requests and emergency wording.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
