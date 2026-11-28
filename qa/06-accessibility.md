# Accessibility QA

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Screen readers, large text, high contrast, reduced motion, color-independent states, captions, haptic optional and hands-free alternatives.

## Implementation contract
Test VoiceOver/TalkBack on device; all interactive controls labeled; no camera-only workflow.

## Acceptance and evidence
Document manual results and fix blockers before release.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
