# Billing and entitlements

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Free manual tracking; Pro proposed $14.99/month; Elite $24.99/month; limits configurable; use native store billing for required mobile digital subscriptions, web Stripe only where allowed.

## Implementation contract
Provider event inbox unique event ID; map products to server entitlements; handle renewals, grace, refunds, restore and cancellation; do not delete user logs on downgrade.

## Acceptance and evidence
Sandbox purchase, duplicate/out-of-order webhook, expired subscription, refund and restore tests.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
