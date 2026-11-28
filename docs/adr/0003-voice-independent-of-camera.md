# ADR-0003 Voice trainer is camera-independent

Status: Accepted (2026-11-28)

## Context
Ledger had F02 depend on F01 (camera). qa/06 forbids camera-only workflows, F09 voice logging must work on manual workouts, and ai/05 requires an entitlement check that F02 did not depend on.

## Decision
F02 depends on F12 (workout builder) and F47 (entitlements). F01 cues are an optional input event stream to the voice session. F09 inherits via F02.

## Consequences
Ledger dependency change. Dependency review: graph remains acyclic (checked by tools/orchestrator validator). F47 must be delivered with a sandbox billing adapter before G3; real store verification stays in G5.
