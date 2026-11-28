# Compliance readiness

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Maintain data inventory, privacy notice, terms, consent records, accessibility and vendor agreements; evaluate consumer health privacy laws, FTC rules and app store policies before launch.

## Implementation contract
No claim of HIPAA compliance without applicability and audit; legal counsel reviews jurisdictions, retention, marketing and nutrition scope.

## Acceptance and evidence
Release requires documented legal review and current store-policy check; not a legal certification.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
