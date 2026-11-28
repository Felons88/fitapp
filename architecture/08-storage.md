# Media architecture

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Private object paths owner UUID/asset UUID; metadata table records MIME, size, checksum, status and consent scope.

## Implementation contract
Upload reservation, signed upload, finalize after type/size validation, strip EXIF, transcode in sandbox; playback signed URL short TTL; delete originals and derivatives.

## Acceptance and evidence
Cross-user URL denial, expired URL, malformed image, oversized file and deletion race tests.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
