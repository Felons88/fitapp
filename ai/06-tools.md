# Coach tool calling

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Allowlisted tools: get_current_workout, get_history_summary, propose_set_log, confirm_set_log, start_rest, suggest_substitution, pause_workout.

## Implementation contract
Model never directly writes DB; validate JSON schema, session owner, current state and version; confirmation for ambiguous weight, plan edits or destructive operations.

## Acceptance and evidence
Prompt injection via notes and media, duplicate call, invalid exercise and stale session tests.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
