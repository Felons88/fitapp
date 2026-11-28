# Database design

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
All user-owned tables have UUID id, owner_id, created_at, updated_at, version; workout_sessions → workout_sets → rep_events with FK; exercises → exercise_media and exercise_muscles; plans → plan_days → plan_exercises; media_assets referenced by reviews/photos.

## Implementation contract
Use SQL migrations, indexes on owner_id and time, unique owner_id/client_operation_id, check constraints for units/status, transactional RPC for set confirmation; soft-delete only where restore required, hard-delete privacy requests.

## Acceptance and evidence
Test migrations on clean and populated DB; RLS for every table and storage object; verify cascade deletion and restore.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
