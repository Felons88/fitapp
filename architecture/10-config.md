# Environment and feature flags

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Separate dev/staging/prod; config schema validates required values at startup; secrets via deployment secret manager.

## Implementation contract
Flags server-authoritative for supported exercise packs, AI provider, subscription experiments; kill switches for live cues and media uploads; no flag bypass of security.

## Acceptance and evidence
Missing configuration fails closed or explicit unavailable state; rollback flag audited.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
