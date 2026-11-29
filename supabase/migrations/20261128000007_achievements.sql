-- F41: achievements. Catalog rows are platform-managed; user unlocks are server-written only.
create table public.achievements (
  code text primary key,
  name text not null,
  description text not null,
  category text not null default 'training',
  published boolean not null default true
);

create table public.user_achievements (
  owner_id uuid not null references auth.users(id) on delete cascade,
  code text not null references public.achievements(code),
  earned_at timestamptz not null default now(),
  primary key (owner_id, code)
);

alter table public.achievements enable row level security;
alter table public.achievements force row level security;
alter table public.user_achievements enable row level security;
alter table public.user_achievements force row level security;
create policy achievements_read on public.achievements for select to authenticated using (published);
create policy user_achievements_read on public.user_achievements for select to authenticated using (owner_id = auth.uid());
grant select on public.achievements to authenticated;
grant select on public.user_achievements to authenticated;

insert into public.achievements (code, name, description, category) values
  ('first_workout', 'First Rep Logged', 'Log your first workout set.', 'training'),
  ('ten_workouts', 'Ten Sessions In', 'Complete ten workouts.', 'training'),
  ('first_pr', 'New Best', 'Set a personal record.', 'training'),
  ('three_week_streak', 'Consistency Builder', 'Hit your weekly target three weeks in a row.', 'consistency'),
  ('volume_10t', 'Ten-Tonne Club', 'Lift 10,000 kg of total confirmed volume.', 'strength');

create or replace function public.emit_workout_completed() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'completed' and old.status is distinct from 'completed' then
    insert into public.outbox_events (event_type, aggregate_id, aggregate_version, payload)
    values ('workout.completed', new.id, new.version, jsonb_build_object('owner_id', new.owner_id));
  end if;
  return new;
end $$;
revoke all on function public.emit_workout_completed() from public, anon, authenticated;
create trigger workout_sessions_completed after update on public.workout_sessions
  for each row execute function public.emit_workout_completed();
