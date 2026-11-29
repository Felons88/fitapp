-- F18 workout calendar: user-scheduled sessions.
-- Planned entries are schedule metadata only — streaks and analytics read
-- workout_sessions, so a scheduled row never counts until it is linked to a
-- real workout via the 'completed' transition.

create table public.scheduled_sessions (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  plan_id uuid references public.plans(id) on delete set null,
  workout_session_id uuid references public.workout_sessions(id) on delete set null,
  local_date date not null,
  title text not null check (char_length(title) between 1 and 120),
  status text not null default 'planned' check (status in ('planned','completed','skipped','rescheduled')),
  reminder_minutes_before integer check (reminder_minutes_before is null or reminder_minutes_before between 0 and 10080),
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id),
  -- a completed entry must point at the real workout that satisfies it
  check (status <> 'completed' or workout_session_id is not null)
);
create index scheduled_sessions_owner_date on public.scheduled_sessions (owner_id, local_date);

do $$
declare t text;
begin
  foreach t in array array['scheduled_sessions'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    execute format('create trigger %I_touch before update on public.%I for each row execute function public.touch_row()', t, t);
    execute format('create trigger %I_owner_fixed before update on public.%I for each row execute function public.protect_owner()', t, t);
    execute format('create policy %I_own on public.%I for all to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid())', t, t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
  end loop;
end $$;
