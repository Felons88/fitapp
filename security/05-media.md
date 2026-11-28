# Media security

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Private upload reservations scoped to actor, asset and size; validate magic bytes; sandbox transcoding; remove EXIF; reject executable content.

## Implementation contract
Do not log URLs or media; prohibit public buckets and arbitrary URL fetch; review access via audited short-lived links.

## Acceptance and evidence
Malicious payload, path traversal, oversized upload, expired signature and cross-tenant tests.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
