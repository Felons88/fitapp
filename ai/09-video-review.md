# Asynchronous video review

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Private upload triggers queued review; worker validates duration and orientation, samples landmarks, evaluates supported rules and generates timecoded observations.

## Implementation contract
Persist model/rule versions, clip offsets and confidence; cancel on deletion; avoid sending raw video to external provider without separate consent.

## Acceptance and evidence
Check timestamp accuracy, job cancellation, unsupported viewpoint and deleted asset race.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
