# Privacy and consent

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Separate OS camera/mic permissions from processing consent; raw live frames ephemeral; cloud image/audio processing disclosed and opt-in where applicable.

## Implementation contract
Version consent receipt; no training use by default; private media and export/delete; data inventory and vendor agreements; legal review for launch jurisdictions.

## Acceptance and evidence
Verify opt-out, withdrawal, deletion, data access and vendor retention configuration.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
