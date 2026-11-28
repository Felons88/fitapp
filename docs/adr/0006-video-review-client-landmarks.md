# ADR-0006 Video review landmark extraction is client-side

Status: Accepted (2026-11-28)

## Context
ai/09 has a server worker sample landmarks, but only an on-device native pose engine is selected (architecture/09).

## Decision
The mobile app runs the same native landmark bridge over a recorded clip and uploads landmark tracks (with model version) for server rule evaluation. Raw video upload is a separate opt-in (ai/09, security/04). No server-side pose runtime is introduced.

## Consequences
F28 server worker is deterministic rule evaluation only. Reviews cannot be run for videos that were never processed on a supported device; the UI must say so.
