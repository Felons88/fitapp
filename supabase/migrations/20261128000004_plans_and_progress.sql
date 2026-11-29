-- F12 routines (plans), F21-F24 analytics. Owner: F12 for plans; F21 for analytics functions.

create table public.plans (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  name text not null check (char_length(name) between 1 and 80),
  goal text check (goal in ('strength','hypertrophy','endurance','general')),
  archived boolean not null default false,
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id)
);
create index plans_owner on public.plans (owner_id, created_at desc);

create table public.plan_days (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  plan_id uuid not null references public.plans(id) on delete cascade,
  position integer not null check (position between 0 and 20),
  name text not null check (char_length(name) between 1 and 80),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (plan_id, position)
);

create table public.plan_exercises (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  plan_day_id uuid not null references public.plan_days(id) on delete cascade,
  exercise_id uuid not null references public.exercises(id),
  position integer not null check (position between 0 and 40),
  target_sets integer not null check (target_sets between 1 and 20),
  rep_min integer not null check (rep_min between 1 and 100),
  rep_max integer not null check (rep_max between 1 and 100),
  rest_seconds integer not null default 90 check (rest_seconds between 0 and 900),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (plan_day_id, position),
  check (rep_max >= rep_min)
);

alter table public.workout_sessions add column plan_day_id uuid references public.plan_days(id) on delete set null;

do $$
declare t text;
begin
  foreach t in array array['plans','plan_days','plan_exercises'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    execute format('create trigger %I_touch before update on public.%I for each row execute function public.touch_row()', t, t);
    execute format('create trigger %I_owner_fixed before update on public.%I for each row execute function public.protect_owner()', t, t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
  end loop;
end $$;

create policy plans_own on public.plans for all to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());
create policy plan_days_own on public.plan_days for all to authenticated
  using (owner_id = auth.uid())
  with check (owner_id = auth.uid() and exists (select 1 from public.plans p where p.id = plan_id and p.owner_id = auth.uid()));
create policy plan_exercises_own on public.plan_exercises for all to authenticated
  using (owner_id = auth.uid())
  with check (owner_id = auth.uid() and exists (select 1 from public.plan_days d where d.id = plan_day_id and d.owner_id = auth.uid()));

-- ---------- analytics (security invoker: RLS limits every function to the caller's rows) ----------
create or replace function public.weight_kg(p_weight numeric, p_unit text) returns numeric
language sql immutable as $$ select case when p_weight is null then null when p_unit = 'lb' then p_weight * 0.45359237 else p_weight end $$;

-- Epley estimate, capped at 12 reps where the formula stops being reliable; null for unloaded sets.
create or replace function public.estimate_1rm(p_weight_kg numeric, p_reps int) returns numeric
language sql immutable as $$
  select case when p_weight_kg is null or p_weight_kg <= 0 or p_reps < 1 or p_reps > 12 then null
              when p_reps = 1 then p_weight_kg else round(p_weight_kg * (1 + p_reps / 30.0), 2) end
$$;

create or replace function public.personal_records()
returns table (exercise_id uuid, best_weight_kg numeric, best_e1rm_kg numeric, best_set_volume_kg numeric, achieved_at timestamptz)
language sql stable security invoker set search_path = public as $$
  with s as (
    select exercise_id, performed_at, reps, public.weight_kg(weight, unit) as kg
      from public.workout_sets where reps >= 1 and weight is not null and weight > 0)
  select exercise_id,
         round(max(kg), 2),
         max(public.estimate_1rm(kg, reps)),
         round(max(kg * reps), 2),
         max(performed_at)
    from s group by exercise_id
$$;

create or replace function public.weekly_volume(p_weeks int default 12)
returns table (week_start date, sets bigint, volume_kg numeric)
language sql stable security invoker set search_path = public as $$
  select date_trunc('week', performed_at at time zone 'utc')::date, count(*),
         round(coalesce(sum(public.weight_kg(weight, unit) * reps), 0), 2)
    from public.workout_sets
   where performed_at >= now() - make_interval(weeks => least(greatest(p_weeks, 1), 104))
   group by 1 order by 1
$$;

revoke all on function public.personal_records(), public.weekly_volume(int) from public, anon;
grant execute on function public.personal_records(), public.weekly_volume(int) to authenticated;
grant execute on function public.weight_kg(numeric,text), public.estimate_1rm(numeric,int) to authenticated;
