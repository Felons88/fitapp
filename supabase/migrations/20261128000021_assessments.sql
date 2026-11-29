-- F30: fitness assessment results. Protocol catalog lives in the domain package
-- (fixed list — comparisons are only valid within one protocol); results are
-- immutable once recorded (new attempts are new rows, never edits).

create table public.assessment_results (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  protocol text not null check (protocol ~ '^[a-z][a-z0-9_]{1,40}$'),
  value numeric not null check (value >= -100 and value <= 100000),
  metric text not null check (metric in ('reps','seconds','cm')),
  conditions jsonb not null default '{}',
  local_date date not null,
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id)
);

alter table public.assessment_results enable row level security;
alter table public.assessment_results force row level security;
create trigger assessment_results_touch before update on public.assessment_results for each row execute function public.touch_row();
create trigger assessment_results_owner_fixed before update on public.assessment_results for each row execute function public.protect_owner();
create policy assessment_results_own on public.assessment_results for all to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());
grant select, insert, delete on public.assessment_results to authenticated;
