# Initial exercise tracking pack

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Initial candidates: bodyweight squat, goblet squat, barbell squat, push-up, dumbbell curl, hammer curl, lateral raise, shoulder press, bench press, bent-over row, deadlift, Romanian deadlift, lunge, step-up, pull-up, plank, calf raise, triceps extension, hip thrust, jumping jack.

## Implementation contract
Each profile defines supported angle, landmark set, movement phases, count rule, confidence gate, cue limits and manual fallback; ship only individually validated candidates.

## Acceptance and evidence
No blanket support claim; per-exercise release flag and reviewer evidence.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
