# ADR-0002 Typed domain routes replace generic feature routes

Status: Accepted (2026-11-28)

## Context
Feature specs define `GET /v1/features/fNN` and `POST /v1/features/fNN/actions` with an untyped `payload`. architecture/03-api defines typed domain routes. Generic action endpoints defeat schema validation, rate limiting per resource and authorization review.

## Decision
No `/v1/features/*` routes are built. Each feature contributes typed resource routes to a single OpenAPI document (`packages/contracts`), generated from Zod schemas. Unknown keys are rejected per route. Each feature PR must list its routes in the ledger evidence.

## Consequences
Amends the "Service and persistence" section of every feature spec. The nine canonical routes in architecture/03-api remain.
