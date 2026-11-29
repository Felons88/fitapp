-- ADR-0001: Idempotency-Key replay store, scoped per owner.
create table public.idempotency_keys (
  owner_id uuid not null references auth.users(id) on delete cascade,
  key uuid not null,
  method text not null,
  path text not null,
  request_hash text not null,
  status_code integer,
  response jsonb,
  created_at timestamptz not null default now(),
  primary key (owner_id, key)
);
create index idempotency_keys_created on public.idempotency_keys (created_at);

alter table public.idempotency_keys enable row level security;
alter table public.idempotency_keys force row level security;
create policy idem_own on public.idempotency_keys for all to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());
grant select, insert, update on public.idempotency_keys to authenticated;
