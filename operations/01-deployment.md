# Deployment

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
CI builds Flutter, Next.js, API and workers; staging mirrors prod isolation; migrations reviewed and applied with backward-compatible changes.

## Implementation contract
Canary or phased release; feature flags; rollback code without destructive migration; secrets environment scoped.

## Acceptance and evidence
Smoke auth, workout, billing sandbox, job and deletion before rollout.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
