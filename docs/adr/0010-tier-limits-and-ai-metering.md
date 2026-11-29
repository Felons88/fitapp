# ADR-0010 Subscription tier limits and AI metering

Status: Accepted (2026-11-28). Values are PROPOSED, not market-validated.

## Context
operations/06-billing leaves Pro/Elite limits "configurable"; ai/10-cost requires reserve-then-reconcile metering and hard caps.

## Decision
- Meters: `voice_seconds`, `coach_text_turns`, `food_photo_requests`, `video_review_minutes`, `equipment_scans`, per calendar month (UTC), per user.
- Defaults live in `packages/contracts/src/entitlements.ts` and are seeded into `tier_limits`; the server table is authoritative and overridable. Clients never decide limits.
- Never metered and never paywalled: manual workout logging, local rep counting/timers, export, deletion, privacy controls, data access after downgrade.
- Reservation: an RPC atomically increments `usage_ledger.reserved` only if `reserved + used + amount <= limit` (row lock), then reconciles actual usage afterwards. Concurrent calls cannot overspend. Provider outage or exhausted quota returns `quota_exceeded` / `unavailable` and the app degrades to manual.
- Free tier default: 20 text turns, 3 equipment scans, no cloud voice/food/video. Pro and Elite values are in code and subject to cost measurement before launch.

## Consequences
Pricing ($14.99 / $24.99) stays a proposal. Limits must be re-derived from measured provider cost per user before any public price is shown. The metering RPC and concurrency test are tracked under F47/F02 evidence.
