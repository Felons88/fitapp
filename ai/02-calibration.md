# Camera calibration

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Before exercise select side/front angle according to exercise profile; guide distance, lighting and body framing; require single visible athlete and relevant joints.

## Implementation contract
Collect neutral pose and sample range, store ephemeral calibration parameters; reject unsupported viewpoints; reacquire after camera move or lost landmarks.

## Acceptance and evidence
Test mirrored views, partial body, poor lighting, background people and camera reposition.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
