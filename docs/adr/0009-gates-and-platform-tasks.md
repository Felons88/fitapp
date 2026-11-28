# ADR-0009 Gate assignment and platform tasks

Status: Accepted (2026-11-28)

## Context
The ledger had no gate per feature, and G1 (auth/manual workflow) has no owning feature for auth, sync or catalog seed.

## Decision
Each ledger entry gets a `gate`. Rule: a feature's gate must be >= the gate of each dependency (enforced by the validator). F21 moves to G1, F18 (depends on F11) to G3, and F47 to G3 (entitlement service with sandbox adapter; verified store billing remains G5 work) because earlier gates depend on them. Non-feature work is tracked in `orchestrator/platform-tasks.json`: P01 auth/session, P02 schema + data ownership + RLS harness, P03 sync journal, P04 catalog seed/content pipeline, P05 CI and evidence capture.
