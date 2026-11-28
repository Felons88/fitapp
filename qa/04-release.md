# Release gates

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
G0 contracts and design; G1 auth/manual workout; G2 verified pose exercises; G3 voice and AI; G4 media/nutrition/recovery; G5 billing/admin; G6 production readiness.

## Implementation contract
Each gate requires code, tests, security, accessibility, observability, docs and human acceptance; orchestrator cannot mark complete without evidence.

## Acceptance and evidence
Audit evidence links, failing tests, missing keys and unfinished features; no false completion.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
