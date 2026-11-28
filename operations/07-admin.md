# Admin console

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Roles support, content reviewer, billing operator, security admin and owner; least privilege; separate admin auth/MFA.

## Implementation contract
Catalog publish workflow draft→review→published; entitlement fixes reasoned and audited; dashboard aggregate data; no bulk health exports by default.

## Acceptance and evidence
Test each role matrix, break-glass expiry and immutable audit records.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
