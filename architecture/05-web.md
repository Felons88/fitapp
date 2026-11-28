# Web architecture

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Next.js public marketing, account portal and separate admin route group; server-side session checks; no browser service-role credentials.

## Implementation contract
Web supports billing where permitted, export and account settings; mobile is primary live coaching client; use CSP and CSRF protections for cookie auth.

## Acceptance and evidence
Verify unauthorized routes, SSR cache isolation and secure cookies.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
