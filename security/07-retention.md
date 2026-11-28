# Retention and deletion

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Proposed defaults: raw live frames zero persistence; optional cloud media until user deletes; operational logs 30 days; audit/billing records retained as legally needed; verify vendor limits.

## Implementation contract
Deletion job enumerates originals, derivatives, caches, memories and provider records; tombstone immediately; backup expiry disclosed; export authenticated and time-limited.

## Acceptance and evidence
Test deletion during job, restore from backup with tombstone replay, vendor retry and export ownership.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
