# Canonical design system

Status: approved proposal for implementation; not runtime-verified.

## Requirements and decisions
Use six PNG references for style; dark #101411, lime #C7FA59, surface #262C28, text #FFFFFF, secondary #A7B0A9; 4px spacing scale, 12–20px radii, accessible contrast.

## Implementation contract
Canonical bottom nav Home, Train, Explore, Progress, Profile; AI Coach accessible from Home and active workout; Nutrition and Recovery from Home and Progress; no conflicting nav from mockups.

## Acceptance and evidence
Check contrast, 44pt/48dp targets, 200% text, reduced motion; treat all mockup numbers as illustrative.

## Failure handling and operational controls
Fail closed for authorization, consent and payment verification. For dependency outages return a typed unavailable state and preserve user work where safe. Record a sanitized request ID and retry only idempotent transient operations. Escalate unresolved safety or privacy failures to the owning squad and disable the affected capability rather than implying success.

## Dependencies and completion
Read [system architecture](../architecture/01-system.md), [security baseline](../security/01-threat-model.md) and [release gates](../qa/04-release.md). Implement the requirements, add automated and manual verification evidence, document measured limitations and update the orchestrator. A specification is not proof of implementation.
