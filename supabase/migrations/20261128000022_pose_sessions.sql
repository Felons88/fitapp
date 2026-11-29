-- F01: pose-coaching session storage. The camera pipeline runs on-device;
-- the backend stores session summaries + events so coaching history is
-- auditable and syncs across devices. Rep counts/cues are client-computed
-- estimates — stored verbatim, never re-claimed as truth server-side.

create table public.pose_sessions (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  exercise_id uuid references public.exercises(id),
  exercise_name text not null default '',
  started_at timestamptz not null,
  ended_at timestamptz,
  reps_counted integer not null default 0 check (reps_counted >= 0),
  cues jsonb not null default '[]',
  summary jsonb not null default '{}',
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id)
);

create table public.pose_events (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  session_id uuid not null references public.pose_sessions(id) on delete cascade,
  kind text not null check (kind in ('rep','cue','note')),
  payload jsonb not null default '{}',
  at timestamptz not null,
  created_at timestamptz not null default now()
);

alter table public.pose_sessions enable row level security;
alter table public.pose_sessions force row level security;
alter table public.pose_events enable row level security;
alter table public.pose_events force row level security;
create trigger pose_sessions_touch before update on public.pose_sessions for each row execute function public.touch_row();
create trigger pose_sessions_owner_fixed before update on public.pose_sessions for each row execute function public.protect_owner();
create policy pose_sessions_own on public.pose_sessions for all to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());
create policy pose_events_own on public.pose_events for all to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());
grant select, insert on public.pose_sessions to authenticated;
grant select, insert on public.pose_events to authenticated;
