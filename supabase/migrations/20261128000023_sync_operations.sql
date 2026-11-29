-- F20: offline-mode sync journal. The client drains queued local mutations
-- here on reconnect; each operation is idempotent per (owner, client_operation_id).
-- status records the reconcile outcome; result carries the server's current
-- resource version or conflict details — the client must not supply either.

create table public.sync_operations (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  client_operation_id uuid not null,
  kind text not null check (kind ~ '^[a-z][a-z0-9_.]{1,60}$'),
  payload jsonb not null default '{}',
  status text not null check (status in ('applied','conflict','rejected')),
  result jsonb not null default '{}',
  created_at timestamptz not null default now(),
  unique (owner_id, client_operation_id)
);

alter table public.sync_operations enable row level security;
alter table public.sync_operations force row level security;
create policy sync_operations_own on public.sync_operations for all to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());
grant select, insert on public.sync_operations to authenticated;
