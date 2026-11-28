# ADR-0005 Telemetry naming

Status: Accepted (2026-11-28)

## Decision
Events use dotted domain names (`workout.started`, `set.confirmed`, `pose.tracking_lost`) as in operations/09. Feature specs' `fNN_started/completed/failed` become the properties `feature=fNN` plus `outcome=started|completed|failed` on a generic `feature.action` event. Properties stay coarse; no raw media, transcripts or health values.
