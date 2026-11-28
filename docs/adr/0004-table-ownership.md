# ADR-0004 Single owning module per table

Status: Accepted (2026-11-28)

## Context
Features list 73 logical entities; 18 are claimed by several features (workout_sets x7, rep_events x3, plans x3, daily_metrics x3, food_entries x3, recovery_checkins x3 and others). The shared-migration rule in orchestrator/01 needs one owner.

## Decision
Every table has exactly one owning module (platform or lowest-numbered feature in the relevant domain) recorded in `docs/data-ownership.md` once authored; other features read through views/RPCs or add their own columns only via a migration reviewed by the architect. Migrations are serialized by timestamp-prefixed files; no two agents edit the same migration.

## Consequences
Blocks migration work until the ownership matrix exists (platform task P02).
