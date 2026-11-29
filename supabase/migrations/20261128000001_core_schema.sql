-- G0/G1 baseline: identity, consent, catalog, workouts, entitlements, metering, outbox, deletion.
-- Table owners are recorded in docs/data-ownership.md (ADR-0004).

create extension if not exists pgcrypto;

-- ---------- helpers ----------
create or replace function public.touch_row() returns trigger
language plpgsql set search_path = public as $$
begin
  new.updated_at := now();
  new.version := coalesce(old.version, 0) + 1;
  return new;
end $$;

create or replace function public.protect_owner() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.owner_id is distinct from old.owner_id then
    raise exception 'owner_id is immutable' using errcode = '42501';
  end if;
  return new;
end $$;

-- ---------- identity ----------
create table public.profiles (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null unique references auth.users(id) on delete cascade,
  display_name text check (char_length(display_name) <= 80),
  unit_system text not null default 'metric' check (unit_system in ('metric','imperial')),
  adult_confirmed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1
);

create table public.consent_events (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  purpose text not null check (purpose in ('camera_local','voice_cloud','food_photo_cloud','video_cloud','coach_memory','analytics','trainer_share','wearable_sync')),
  granted boolean not null,
  policy_version text not null,
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id)
);
create index consent_events_owner_time on public.consent_events (owner_id, created_at desc);

-- ---------- catalog (published read-only) ----------
create table public.exercises (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique,
  name text not null,
  pattern text not null,
  equipment text[] not null default '{}',
  difficulty text not null check (difficulty in ('beginner','intermediate','advanced')),
  instructions text not null default '',
  status text not null default 'draft' check (status in ('draft','review','published','archived')),
  camera_tracking_status text not null default 'unsupported' check (camera_tracking_status in ('unsupported','research','validated')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  -- camera coaching may only be validated for published exercises
  check (camera_tracking_status <> 'validated' or status = 'published')
);

create table public.exercise_muscles (
  exercise_id uuid not null references public.exercises(id) on delete cascade,
  muscle text not null,
  role text not null check (role in ('primary','secondary')),
  primary key (exercise_id, muscle)
);

create table public.exercise_media (
  id uuid primary key default gen_random_uuid(),
  exercise_id uuid not null references public.exercises(id) on delete cascade,
  kind text not null check (kind in ('video','thumbnail','caption','anatomy')),
  storage_path text not null,
  license_id text not null check (char_length(license_id) > 0),
  license_holder text not null,
  license_evidence_url text not null,
  status text not null default 'draft' check (status in ('draft','review','published','archived')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1
);

-- ---------- workouts ----------
create table public.workout_sessions (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  title text not null check (char_length(title) between 1 and 120),
  status text not null default 'active' check (status in ('active','paused','completed','abandoned')),
  started_at timestamptz not null,
  ended_at timestamptz,
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id),
  check (ended_at is null or ended_at >= started_at)
);
create index workout_sessions_owner_started on public.workout_sessions (owner_id, started_at desc);

create table public.workout_sets (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  workout_id uuid not null references public.workout_sessions(id) on delete cascade,
  exercise_id uuid not null references public.exercises(id),
  set_index integer not null check (set_index between 0 and 99),
  reps integer not null check (reps between 0 and 500),
  weight numeric(7,2) check (weight is null or weight between 0 and 1000),
  unit text not null check (unit in ('kg','lb')),
  rpe numeric(3,1) check (rpe is null or rpe between 1 and 10),
  source text not null check (source in ('manual','voice','camera')),
  performed_at timestamptz not null,
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id),
  unique (workout_id, exercise_id, set_index)
);
create index workout_sets_owner_time on public.workout_sets (owner_id, performed_at desc);

create table public.rep_events (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  set_id uuid not null references public.workout_sets(id) on delete cascade,
  seq integer not null check (seq >= 1),
  at_ms integer not null check (at_ms >= 0),
  confidence numeric(4,3) check (confidence between 0 and 1),
  provenance text not null check (provenance in ('camera','user_edit','voice')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (set_id, seq)
);

-- ---------- entitlements and metering (server-written only) ----------
create table public.entitlements (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null unique references auth.users(id) on delete cascade,
  tier text not null default 'free' check (tier in ('free','pro','elite')),
  source text not null check (source in ('default','store','stripe','admin_grant','sandbox')),
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1
);

create table public.tier_limits (
  tier text not null check (tier in ('free','pro','elite')),
  meter text not null,
  monthly_limit integer not null check (monthly_limit >= 0),
  primary key (tier, meter)
);

create table public.usage_ledger (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  meter text not null,
  period text not null check (period ~ '^\d{4}-\d{2}$'),
  reserved integer not null default 0 check (reserved >= 0),
  used integer not null default 0 check (used >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, meter, period)
);

-- ---------- platform ----------
create table public.outbox_events (
  event_id uuid primary key default gen_random_uuid(),
  event_type text not null,
  aggregate_id uuid not null,
  aggregate_version integer not null,
  payload jsonb not null default '{}',
  occurred_at timestamptz not null default now(),
  lease_until timestamptz,
  attempts integer not null default 0,
  dead_letter_reason text,
  processed_at timestamptz
);
create index outbox_pending on public.outbox_events (occurred_at) where processed_at is null and dead_letter_reason is null;

create table public.consumed_events (
  consumer text not null,
  event_id uuid not null,
  processed_at timestamptz not null default now(),
  primary key (consumer, event_id)
);

create table public.deletion_requests (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  status text not null default 'tombstoned' check (status in ('tombstoned','processing','completed','failed')),
  steps jsonb not null default '[]',
  requested_at timestamptz not null default now(),
  completed_at timestamptz,
  client_operation_id uuid not null,
  unique (owner_id, client_operation_id)
);

create table public.audit_log (
  id bigint generated always as identity primary key,
  actor_id uuid,
  action text not null,
  target text,
  detail jsonb not null default '{}',
  created_at timestamptz not null default now()
);

-- audit log is append-only
create or replace function public.audit_immutable() returns trigger
language plpgsql set search_path = public as $$
begin raise exception 'audit_log is append-only'; end $$;
create trigger audit_no_update before update or delete on public.audit_log
  for each row execute function public.audit_immutable();

-- ---------- triggers ----------
do $$
declare t text;
begin
  foreach t in array array['profiles','consent_events','exercises','exercise_media','workout_sessions','workout_sets','rep_events','entitlements','usage_ledger'] loop
    execute format('create trigger %I_touch before update on public.%I for each row execute function public.touch_row()', t, t);
  end loop;
  foreach t in array array['profiles','consent_events','workout_sessions','workout_sets','rep_events','entitlements','usage_ledger'] loop
    execute format('create trigger %I_owner_fixed before update on public.%I for each row execute function public.protect_owner()', t, t);
  end loop;
end $$;

-- ---------- RLS: enable everywhere, default deny ----------
do $$
declare r record;
begin
  for r in select tablename from pg_tables where schemaname = 'public' loop
    execute format('alter table public.%I enable row level security', r.tablename);
    execute format('alter table public.%I force row level security', r.tablename);
  end loop;
end $$;

revoke all on all tables in schema public from anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;

-- user-owned rows
create policy profiles_own on public.profiles for all to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());
grant select, insert, update on public.profiles to authenticated;

create policy consent_read on public.consent_events for select to authenticated using (owner_id = auth.uid());
create policy consent_insert on public.consent_events for insert to authenticated with check (owner_id = auth.uid());
grant select, insert on public.consent_events to authenticated;   -- append-only for clients

create policy sessions_own on public.workout_sessions for all to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());
grant select, insert, update, delete on public.workout_sessions to authenticated;

create policy sets_own on public.workout_sets for all to authenticated
  using (owner_id = auth.uid()) with check (
    owner_id = auth.uid()
    and exists (select 1 from public.workout_sessions s where s.id = workout_id and s.owner_id = auth.uid()));
grant select, insert, update, delete on public.workout_sets to authenticated;

create policy reps_own on public.rep_events for all to authenticated
  using (owner_id = auth.uid()) with check (
    owner_id = auth.uid()
    and exists (select 1 from public.workout_sets s where s.id = set_id and s.owner_id = auth.uid()));
grant select, insert, update, delete on public.rep_events to authenticated;

-- server-written, user-readable
create policy entitlements_read on public.entitlements for select to authenticated using (owner_id = auth.uid());
grant select on public.entitlements to authenticated;
create policy usage_read on public.usage_ledger for select to authenticated using (owner_id = auth.uid());
grant select on public.usage_ledger to authenticated;
create policy deletion_read on public.deletion_requests for select to authenticated using (owner_id = auth.uid());
grant select on public.deletion_requests to authenticated;

-- catalog: published read-only
create policy exercises_published on public.exercises for select to authenticated using (status = 'published');
grant select on public.exercises to authenticated;
create policy muscles_published on public.exercise_muscles for select to authenticated
  using (exists (select 1 from public.exercises e where e.id = exercise_id and e.status = 'published'));
grant select on public.exercise_muscles to authenticated;
create policy media_published on public.exercise_media for select to authenticated
  using (status = 'published' and exists (select 1 from public.exercises e where e.id = exercise_id and e.status = 'published'));
grant select on public.exercise_media to authenticated;
create policy limits_read on public.tier_limits for select to authenticated using (true);
grant select on public.tier_limits to authenticated;
-- outbox_events, consumed_events, audit_log: no policies and no grants => service role only.

-- ---------- transactional, idempotent set confirmation ----------
create or replace function public.confirm_set(
  p_op uuid, p_set_id uuid, p_workout uuid, p_exercise uuid, p_index int, p_reps int,
  p_weight numeric, p_unit text, p_rpe numeric, p_source text, p_performed_at timestamptz)
returns public.workout_sets
language plpgsql security invoker set search_path = public as $$
declare v_row public.workout_sets; v_status text;
begin
  select * into v_row from public.workout_sets where owner_id = auth.uid() and client_operation_id = p_op;
  if found then
    if v_row.id <> p_set_id or v_row.workout_id <> p_workout or v_row.exercise_id <> p_exercise
       or v_row.reps <> p_reps or v_row.set_index <> p_index then
      raise exception 'idempotency key reused with different body' using errcode = '22023';
    end if;
    return v_row;
  end if;
  select status into v_status from public.workout_sessions where id = p_workout and owner_id = auth.uid();
  if v_status is null then raise exception 'workout not found' using errcode = 'P0002'; end if;
  if v_status in ('completed','abandoned') then raise exception 'workout closed' using errcode = '55000'; end if;
  insert into public.workout_sets (id, owner_id, workout_id, exercise_id, set_index, reps, weight, unit, rpe, source, performed_at, client_operation_id)
  values (p_set_id, auth.uid(), p_workout, p_exercise, p_index, p_reps, p_weight, p_unit, p_rpe, p_source, p_performed_at, p_op)
  returning * into v_row;
  return v_row;
end $$;
grant execute on function public.confirm_set(uuid,uuid,uuid,uuid,int,int,numeric,text,numeric,text,timestamptz) to authenticated;

create or replace function public.emit_set_confirmed() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.outbox_events (event_type, aggregate_id, aggregate_version, payload)
  values ('set.confirmed', new.id, new.version, jsonb_build_object('workout_id', new.workout_id));
  return new;
end $$;
revoke all on function public.emit_set_confirmed() from public, anon, authenticated;
create trigger workout_sets_outbox after insert on public.workout_sets
  for each row execute function public.emit_set_confirmed();
