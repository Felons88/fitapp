# Threat model

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Assets: identity, workout logs, photos/video, mic data, billing and admin access; adversaries: other users, malicious clients, compromised vendor, abusive staff.

## Implementation contract
STRIDE review per boundary; RLS and scoped tokens, signed uploads, rate limits, verified webhooks, audit trail and vendor isolation.

## Acceptance and evidence
Maintain threat register with severity, owner and mitigation; block release for unresolved critical/high risk.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
