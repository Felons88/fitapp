# Provider adapters

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
OpenAI realtime voice, OpenRouter text, native pose engine, RevenueCat/store billing, Stripe eligible web, FCM/APNs, optional HealthKit/Health Connect.

## Implementation contract
Adapters expose capabilities, timeouts, quotas and normalized errors; sandbox mocks for each; pin supported versions after verification; missing keys disable feature safely.

## Acceptance and evidence
Provider outage, malformed response, rate limit and key rotation test.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
