# Realtime voice

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Backend issues ephemeral provider credential after entitlement check; mobile negotiates WebRTC; push-to-talk and optional hands-free with explicit mic state.

## Implementation contract
Stream structured set/rest/cue events, not full video; cancel assistant speech on interruption; local fallback TTS for counters; end session on background or revoke.

## Acceptance and evidence
Test echo, packet loss, barge-in, accidental activation and credential expiry; cap session duration and usage.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
