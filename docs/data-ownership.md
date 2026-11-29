# Data ownership matrix (ADR-0004)

One owning module per table. Other modules read via views/RPCs or request a migration reviewed by the architect.

| Table | Owner | Client access (RLS) |
|---|---|---|
| profiles, consent_events | P01 auth / F48 privacy | own rows; consent append-only |
| exercises, exercise_muscles, exercise_media | P04 catalog / F13 | published read-only |
| workout_sessions, workout_sets, rep_events | F12 builder (logging core) | own rows |
| entitlements, tier_limits, usage_ledger | F47 | read own / read limits; server-written |
| idempotency_keys | platform | own rows |
| outbox_events, consumed_events, audit_log | platform | none (service role only) |
| deletion_requests | F48 | read own; server-written |

Not yet created: plans/plan_days/plan_exercises (F12/F11), food_entries (F33 owns; F31/F32/F35 consume), daily_metrics and recovery_checkins (F21/F37/F38), media_assets and progress_photos (F25), calendar_entries (F18), notifications (F44). Each ships with its feature migration and RLS test.
