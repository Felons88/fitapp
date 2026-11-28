# ADR-0001 Idempotency and versioning use HTTP headers

Status: Accepted (2026-11-28)

## Context
architecture/03-api requires `Idempotency-Key` and `If-Match`. All 50 feature specs and architecture/02-data use body fields `client_operation_id` and `expected_version`.

## Decision
Mutations take `Idempotency-Key` (UUID) and edits take `If-Match: "<version>"`. The server persists the key in the `client_operation_id` column (unique per owner_id), so the data model is unchanged. Request bodies must not contain either field. A reused key with a different body hash returns 422; a stale version returns 409 with the current resource.

## Consequences
Amends the "Operations" sentence in every features/F*.md. OpenAPI declares both headers as shared parameters. Offline journal (architecture/06) stores the key as the operation UUID.
