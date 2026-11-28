# Authentication

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Supabase Auth email and optional Apple/Google sign-in; verify token issuer, audience and expiry on server; secure storage for refresh credentials.

## Implementation contract
Session rotation, logout revoke, step-up MFA for admin and destructive actions; account linking verified; no account enumeration.

## Acceptance and evidence
Expired token, replay, account linking, revoked session and MFA enforcement tests.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
