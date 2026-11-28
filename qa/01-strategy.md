# Testing strategy

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Unit tests for calculations and state machines; contract tests API; integration RLS and jobs; device E2E; visual regression; safety and AI evaluation.

## Implementation contract
CI requires lint, typecheck, tests, dependency scan, migration validation and artifact evidence; no mocked-only claim for real integrations.

## Acceptance and evidence
Every F01–F50 maps to tests; release requires all P0 pass and documented remaining risk.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
