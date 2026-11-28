# Flutter architecture

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Feature-first modules with presentation, application, domain and data layers; Riverpod state, typed routing, repository adapters, local SQLite journal.

## Implementation contract
Camera lifecycle tied to foreground route; use native bridge for frame processing, not Dart copies; cancel streams on disposal; use monotonic clock for timers.

## Acceptance and evidence
Test rotation, background, memory pressure, denied permissions and interrupted navigation.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
