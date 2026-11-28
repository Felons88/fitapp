# Device test matrix

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Test representative low/mid/high Android and iOS devices, front/rear camera, portrait/landscape, 30/60fps inputs, Bluetooth audio and poor network.

## Implementation contract
Measure frame rate, battery, thermal state, memory, camera permission and interruptions; define minimum supported OS after actual testing.

## Acceptance and evidence
Record model/OS, run ID, measured results and failures; disable unsupported configurations.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
