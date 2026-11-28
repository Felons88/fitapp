# Pose pipeline

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Capture YUV frames on device; convert orientation and mirroring; run landmark detector on dedicated native thread; emit timestamp, normalized landmarks, visibility and model version.

## Implementation contract
Drop stale frames rather than queue; target 15–30 fps on capable devices; adapt resolution and frame rate under thermal pressure; raw frames remain ephemeral.

## Acceptance and evidence
Benchmark latency and battery on low/mid/high devices; verify no network frame upload in default mode.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
