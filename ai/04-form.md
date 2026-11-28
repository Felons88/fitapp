# Form rules and validation

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Rules defined by exercise, camera angle, joints, proxy, threshold range, dwell, confidence, severity and cue template; version immutable after publication.

## Implementation contract
Prefer observable cues; avoid claims about spinal loading, injury or muscle activation; uncertainty suppresses cue; throttle repeated feedback; coach cannot override rules.

## Acceptance and evidence
Review labeled true/false cues with qualified exercise professional; target precision ≥90% on supported conditions, publish limitations; no release if subgroup performance materially worse.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
