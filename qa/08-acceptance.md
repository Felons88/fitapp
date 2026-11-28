# End-to-end scenarios

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
New user creates plan, logs workout offline, syncs, views progress; camera setup and rep correction; voice command confirmation; media review and deletion; subscribe/restore/cancel.

## Implementation contract
Run using real staging integrations plus device; verify data persistence and permission boundaries; capture evidence with synthetic accounts.

## Acceptance and evidence
Every scenario must have reproducible steps, expected result, actual result and artifact link.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
