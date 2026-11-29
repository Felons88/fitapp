-- F29 weekly AI performance reports.
--
-- weekly_reports holds deterministic aggregates per owner per ISO week
-- (week_start is always the UTC Monday). `narrative` stays NULL until an
-- AI-assisted pipeline writes one — a null narrative means "metrics only",
-- which clients render honestly instead of fabricating text.
--
-- Rows are server-written through public.generate_weekly_report (security
-- definer): authenticated callers may only generate for themselves; the
-- worker (service role / no JWT claims) may generate for any owner.

create table public.weekly_reports (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  week_start date not null check (week_start = date_trunc('week', week_start)::date),
  metrics jsonb not null default '{}',
  narrative text check (narrative is null or char_length(narrative) between 1 and 4000),
  source text not null default 'deterministic' check (source in ('deterministic','ai_assisted')),
  generated_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, week_start)
);
create index weekly_reports_owner_week on public.weekly_reports (owner_id, week_start desc);

-- Deterministic aggregates for one owner over [week_start, week_start+7).
-- Internal only: security definer so it can read across RLS for the owner the
-- caller is authorized to generate for (enforced by generate_weekly_report).
create or replace function public.compute_weekly_metrics(p_owner uuid, p_week_start date)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_end date := p_week_start + 7;
  v_workouts int; v_sets int; v_reps int; v_volume numeric; v_prs int; v_streak int;
  v_top jsonb;
begin
  select count(*)::int into v_workouts
    from public.workout_sessions
   where owner_id = p_owner and status = 'completed'
     and started_at >= p_week_start and started_at < v_end;

  select count(*)::int,
         coalesce(sum(s.reps), 0)::int,
         coalesce(round(sum(public.weight_kg(s.weight, s.unit) * s.reps), 2), 0)
    into v_sets, v_reps, v_volume
    from public.workout_sets s
   where s.owner_id = p_owner and s.performed_at >= p_week_start and s.performed_at < v_end;

  -- exercises whose all-time best load was (re)achieved inside this week
  with wk as (
    select exercise_id, max(public.weight_kg(weight, unit)) as best
      from public.workout_sets
     where owner_id = p_owner and performed_at >= p_week_start and performed_at < v_end
       and weight is not null and weight > 0 and reps >= 1
     group by exercise_id
  ), alltime as (
    select exercise_id, max(public.weight_kg(weight, unit)) as best
      from public.workout_sets
     where owner_id = p_owner and weight is not null and weight > 0 and reps >= 1
     group by exercise_id
  )
  select count(*)::int into v_prs
    from wk join alltime using (exercise_id) where wk.best >= alltime.best;

  -- consecutive ISO weeks ending at p_week_start with >=1 completed session
  with weeks as (
    select distinct date_trunc('week', started_at at time zone 'utc')::date as ws
      from public.workout_sessions
     where owner_id = p_owner and status = 'completed' and started_at < v_end
  ), numbered as (
    select (p_week_start - ws) / 7 as ago from weeks where ws <= p_week_start
  ), islands as (
    select ago, ago - row_number() over (order by ago)::int as grp from numbered
  )
  select coalesce((select count(*)::int from islands i
                    where i.grp = (select grp from islands where ago = 0)), 0)
    into v_streak;

  select coalesce(jsonb_agg(t order by t.volume_kg desc, t.name), '[]'::jsonb) into v_top
    from (
      select s.exercise_id, e.name, count(*)::int as sets, sum(s.reps)::int as reps,
             round(sum(public.weight_kg(s.weight, s.unit) * s.reps), 2) as volume_kg
        from public.workout_sets s join public.exercises e on e.id = s.exercise_id
       where s.owner_id = p_owner and s.performed_at >= p_week_start and s.performed_at < v_end
       group by s.exercise_id, e.name
       order by volume_kg desc, e.name
       limit 5
    ) t;

  return jsonb_build_object(
    'week_start', p_week_start,
    'workouts', v_workouts,
    'sets', v_sets,
    'reps', v_reps,
    'volume_kg', v_volume,
    'streak_weeks', v_streak,
    'pr_count', v_prs,
    'top_exercises', v_top);
end $$;
revoke all on function public.compute_weekly_metrics(uuid, date) from public, anon, authenticated;

-- Upserts the deterministic report row for one owner+week and emits the
-- report.weekly_ready outbox event (notification hook for F44). Idempotent:
-- re-running the same week overwrites metrics and clears any narrative back
-- to metrics-only with source='deterministic'.
create or replace function public.generate_weekly_report(p_owner uuid, p_week_start date)
returns public.weekly_reports
language plpgsql security definer set search_path = public as $$
declare
  v_row public.weekly_reports;
begin
  -- authenticated callers may only generate their own report; the worker
  -- connects without JWT claims (auth.uid() is null) and may target any owner.
  if auth.uid() is not null and auth.uid() <> p_owner then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if p_week_start is null or p_week_start <> date_trunc('week', p_week_start)::date then
    raise exception 'week_start must be an ISO week Monday' using errcode = '22023';
  end if;
  if p_week_start >= date_trunc('week', now() at time zone 'utc')::date then
    raise exception 'week is not complete yet' using errcode = '22023';
  end if;

  insert into public.weekly_reports (owner_id, week_start, metrics, narrative, source, generated_at)
  values (p_owner, p_week_start, public.compute_weekly_metrics(p_owner, p_week_start), null, 'deterministic', now())
  on conflict (owner_id, week_start) do update
    set metrics = excluded.metrics, narrative = null, source = 'deterministic', generated_at = now()
  returning * into v_row;

  insert into public.outbox_events (event_type, aggregate_id, aggregate_version, payload)
  values ('report.weekly_ready', v_row.id, v_row.version,
          jsonb_build_object('owner_id', p_owner, 'week_start', p_week_start));
  return v_row;
end $$;
revoke all on function public.generate_weekly_report(uuid, date) from public, anon;
grant execute on function public.generate_weekly_report(uuid, date) to authenticated;

-- ---------- RLS: owner reads only; no client write path ----------
alter table public.weekly_reports enable row level security;
alter table public.weekly_reports force row level security;

create trigger weekly_reports_touch before update on public.weekly_reports
  for each row execute function public.touch_row();
create trigger weekly_reports_owner_fixed before update on public.weekly_reports
  for each row execute function public.protect_owner();

create policy weekly_reports_read on public.weekly_reports for select to authenticated
  using (owner_id = auth.uid());
grant select on public.weekly_reports to authenticated;
