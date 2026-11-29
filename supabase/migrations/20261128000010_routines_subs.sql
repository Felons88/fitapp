-- F14 custom routine management, F16 smart exercise substitutions.
--
-- Table choice (spec-driven): the routine-builder spec names the logical
-- entities `routines, routine_exercises` — a single flat, ordered exercise
-- list per routine. The plans -> plan_days -> plan_exercises tree from
-- migration 0004 models multi-day programs and already serves /v1/plans, so
-- routines get dedicated tables instead of overloading the plan hierarchy.
-- F16 names `exercise_substitutions` (catalog of allowed swaps, admin/seeded)
-- and mutates `plan_exercises` (the substitute action swaps one entry).

-- ---------- F14 routines ----------
create table public.routines (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  name text not null check (char_length(name) between 1 and 80),
  archived boolean not null default false,
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id)
);
create index routines_owner on public.routines (owner_id, created_at desc);

create table public.routine_exercises (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  routine_id uuid not null references public.routines(id) on delete cascade,
  exercise_id uuid not null references public.exercises(id),
  position integer not null check (position between 0 and 40),
  target_sets integer not null check (target_sets between 1 and 20),
  rep_min integer not null check (rep_min between 1 and 100),
  rep_max integer not null check (rep_max between 1 and 100),
  rest_seconds integer not null default 90 check (rest_seconds between 0 and 900),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (routine_id, position),
  check (rep_max >= rep_min)
);
create index routine_exercises_routine on public.routine_exercises (routine_id, position);

-- ---------- F16 substitution rules (catalog; admin/seeded only) ----------
-- A rule allows swapping from_exercise_id -> to_exercise_id. Both endpoints
-- must be published before the rule is visible to clients (see policy below).
create table public.exercise_substitutions (
  id uuid primary key default gen_random_uuid(),
  from_exercise_id uuid not null references public.exercises(id),
  to_exercise_id uuid not null references public.exercises(id),
  reason_code text not null check (reason_code in ('equipment','injury','preference')),
  note text not null default '',
  provisional boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (from_exercise_id, to_exercise_id, reason_code),
  check (from_exercise_id <> to_exercise_id)
);
create index exercise_subs_from on public.exercise_substitutions (from_exercise_id, reason_code);

-- Audit of applied swaps: which plan entry traded which exercise for which,
-- and under which reason code. Append-only for clients (select + insert).
create table public.plan_exercise_substitutions (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  plan_exercise_id uuid not null references public.plan_exercises(id) on delete cascade,
  from_exercise_id uuid not null references public.exercises(id),
  to_exercise_id uuid not null references public.exercises(id),
  reason_code text not null check (reason_code in ('equipment','injury','preference')),
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id)
);
create index plan_exercise_subs_entry on public.plan_exercise_substitutions (plan_exercise_id, created_at);

-- ---------- RLS: enable + force, triggers, grants ----------
do $$
declare t text;
begin
  foreach t in array array['routines','routine_exercises','exercise_substitutions','plan_exercise_substitutions'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    execute format('create trigger %I_touch before update on public.%I for each row execute function public.touch_row()', t, t);
  end loop;
  -- protect_owner only applies to tables with an owner_id column;
  -- exercise_substitutions is an admin-managed catalog table without one.
  foreach t in array array['routines','routine_exercises','plan_exercise_substitutions'] loop
    execute format('create trigger %I_owner_fixed before update on public.%I for each row execute function public.protect_owner()', t, t);
  end loop;
end $$;

grant select, insert, update, delete on public.routines, public.routine_exercises to authenticated;
grant select, insert on public.plan_exercise_substitutions to authenticated;  -- audit: append-only
grant select on public.exercise_substitutions to authenticated;               -- catalog: read-only for clients

create policy routines_own on public.routines for all to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());
create policy routine_exercises_own on public.routine_exercises for all to authenticated
  using (owner_id = auth.uid())
  with check (owner_id = auth.uid() and exists (select 1 from public.routines r where r.id = routine_id and r.owner_id = auth.uid()));

-- catalog entities use a published read policy: a rule is visible only while
-- both endpoint exercises are published.
create policy exercise_subs_published on public.exercise_substitutions for select to authenticated
  using (exists (select 1 from public.exercises f where f.id = from_exercise_id and f.status = 'published')
     and exists (select 1 from public.exercises t where t.id = to_exercise_id and t.status = 'published'));

create policy plan_ex_subs_select on public.plan_exercise_substitutions for select to authenticated
  using (owner_id = auth.uid());
create policy plan_ex_subs_insert on public.plan_exercise_substitutions for insert to authenticated
  with check (owner_id = auth.uid()
    and exists (select 1 from public.plan_exercises e where e.id = plan_exercise_id and e.owner_id = auth.uid()));

-- ---------- seeded demo rules (provisional content) ----------
-- Applies only where matching published exercises already exist in the local
-- catalog; no-op otherwise. All seeded rules are marked provisional.
insert into public.exercise_substitutions (from_exercise_id, to_exercise_id, reason_code, note, provisional)
select f.id, t.id, v.reason_code, v.note, true
from (values
  ('barbell-squat',       'goblet-squat',          'equipment',  'Dumbbell or kettlebell alternative when no barbell or rack is available'),
  ('barbell-squat',       'bodyweight-squat',      'equipment',  'Bodyweight fallback when no external load is available'),
  ('barbell-bench-press', 'dumbbell-bench-press',  'equipment',  'Dumbbells when a barbell is unavailable'),
  ('barbell-bench-press', 'push-up',               'equipment',  'Bodyweight pressing pattern when no bench is available'),
  ('pull-up',             'band-assisted-pull-up', 'injury',     'Reduced-load vertical pull while managing symptoms'),
  ('barbell-deadlift',    'romanian-deadlift',     'preference', 'Hinge pattern with lighter loading demands')
) as v(from_slug, to_slug, reason_code, note)
join public.exercises f on f.slug = v.from_slug and f.status = 'published'
join public.exercises t on t.slug = v.to_slug and t.status = 'published'
on conflict do nothing;
