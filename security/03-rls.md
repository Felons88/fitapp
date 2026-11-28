# Authorization

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Enable RLS on all tenant data; default deny; owner_id = auth.uid() for user rows; trainer read only via active scoped relationship; catalog published read only.

## Implementation contract
Service role confined to backend workers; set search_path for privileged functions; explicitly grant RPC execution; storage policies mirror ownership.

## Acceptance and evidence
Two-user negative tests for every resource and action; CI checks RLS enabled.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
