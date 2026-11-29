# Implementation report (latest milestone)

## Since c0e81d3 (previous milestone), via 4 background subagents + integration
- F20: full offline journal in Flutter — Journal + FileJournalStore, SyncEngine (FIFO, Idempotency-Key replay, bounded backoff, 409 server_wins), PendingWorkoutJournal seam. 12 tests.
- F43/F46: social backend — friendship pairs w/ block-hiding partial index, visibility gate, challenges + member transitions, friend_activity + challenge_progress RPCs on real data. 13 endpoints, 7 tests.
- F48: web /settings/privacy — consent toggles, export download, deletion w/ DELETE-gate + reauth state. 8 lib tests.
- F41: achievement read API; worker unlocks via outbox events.
- Orchestrator CLI: leases/heartbeat/recover/regress/status. 15 tests.
- packages/providers: labeled sandbox adapters for all credential-blocked integrations.
- Bug fixed: workers only claim events their consumers handle (claim_outbox types filter, migration 0009).

## In flight (3 subagents)
- Mobile auth (GoTrue REST) + RepSenseApi transport + login/register/recovery screens.
- Marketing site: /pricing /features /support /legal/*.
- F14 + F16 backend (canonical: muscle anatomy + substitutions).
