# Navigation and screen map

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Routes /onboarding, /home, /train, /train/routine/:id, /train/session/:id, /train/live/:id, /coach, /explore, /exercise/:id, /progress, /nutrition, /recovery, /profile, /billing, /privacy.

## Implementation contract
Deep links validate auth and resource ownership; restore active session after restart; modal camera setup and rest controls; no route transition bleeds.

## Acceptance and evidence
Back gestures, notification deep links, offline and expired sessions tested.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
