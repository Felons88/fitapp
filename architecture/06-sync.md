# Offline and conflict resolution

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Local SQLite stores confirmed/pending records; operations carry UUID, actor, entity, version and dependency IDs.

## Implementation contract
Sync in dependency order; retry idempotently; conflict on concurrent edits to same set; present local and remote values; never last-write-wins for weight or reps.

## Acceptance and evidence
Airplane-mode workout, reconnect, duplicate replay, account switch and logout wipe tests.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
