# Rep counting algorithm

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
State machine READY → ECCENTRIC → BOTTOM → CONCENTRIC → COMPLETE; thresholds specific to exercise; use smoothing, hysteresis, min dwell and confidence gates.

## Implementation contract
Count once per valid full cycle; assign monotonic sequence and timestamps; missing frames transition to LOST and require recovery; user edits override count with provenance.

## Acceptance and evidence
Gold labels by independent reviewers; target ≥95% count accuracy on supported clear clips before launch; report error by exercise and condition.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
