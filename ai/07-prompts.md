# Prompt governance

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
System prompt: coach from verified workout data; distinguish observation from inference; concise cues; never diagnose; stop exercise on reported pain; respect user silence and consent.

## Implementation contract
Version prompt, model, schema and eval dataset; output structured coaching event with observation, confidence, cue and source IDs; sanitize untrusted inputs.

## Acceptance and evidence
Golden test cases for pain, low confidence, prompt injection, unsupported exercise and abusive requests.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
