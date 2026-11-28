# ADR-0007 Stack, repo layout and test strategy

Status: Accepted (2026-11-28)

## Decision
- Monorepo with pnpm workspaces: `apps/api` (Fastify, TypeScript), `apps/web` (Next.js incl. admin route group), `apps/worker`, `apps/mobile` (Flutter), `packages/contracts` (Zod -> OpenAPI -> generated Dart client), `supabase/migrations`, `tools/`.
- Jobs use the transactional outbox plus Postgres leases (`FOR UPDATE SKIP LOCKED`); no extra queue service.
- Node and Flutter versions are pinned at scaffold time from the installed toolchain and recorded in `.tool-versions`.
- RLS and migration tests run against real Postgres (pgTAP/SQL tests), never mocks.

## Known environment limits (2026-11-28)
pnpm not installed; Docker daemon not running, so local Supabase/Postgres is unavailable until started. iOS builds and any physical-device evidence require macOS and devices not available here. Affected features cannot exceed "review" status without that evidence.
