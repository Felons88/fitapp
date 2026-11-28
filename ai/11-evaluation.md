# AI evaluation program

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Build consented or licensed labeled clips across exercises, body shapes, clothing, lighting, camera angles and device classes; hold out participants by split.

## Implementation contract
Measure rep error, cue precision/recall, abstention, latency and subgroup gaps; freeze test set; log model and rule versions; human review ambiguous labels.

## Acceptance and evidence
Publish release report; block feature promotion when thresholds or fairness review fail; no synthetic-only validation.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
