# ADR-0008 Effectively-once event processing

Status: Accepted (2026-11-28)

## Decision
Delivery is at-least-once. "Exactly-once effect" in architecture/07 means every consumer dedupes by `event_id` inside the same transaction as its side effect. A crash-between-publish-and-ack test is mandatory for each consumer.
