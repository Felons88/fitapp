# Backup and disaster recovery

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Daily backups plus point-in-time recovery where configured; encrypted and access controlled; proposed RPO 24h, RTO 4h subject to plan validation.

## Implementation contract
Restore isolated environment, verify counts and integrity, replay privacy tombstones, rotate credentials after incident.

## Acceptance and evidence
Quarterly restore drill with measured RPO/RTO; document actual results.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
