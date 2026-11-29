# Release readiness — NOT READY

Gate state: G0 incomplete (no auth UI [in progress], no mobile API wiring [in progress], no Sentry DSN, no release builds, no Dart client gen). 0/50 features `verified` (requires independent review). 20 `partial`. 30 `specified`.

Hard release blockers: all credentials (orchestrator/blockers.json), camera validation data, licensed exercise media, physical devices/macOS, legal review of legal pages, real billing verification.

Sandbox-only integrations must not ship as production: voice coach (F02), LLM features (F10/F11/F15/F29/F31/F34/F45), billing (F47), notifications (F44), storage media (F25/F28).
