-- F19 specialized career training: curated program catalog + enrollments.
--
-- program_templates / program_days are platform-managed catalog rows: published
-- rows are readable by any authenticated user; writes are service-role only
-- (authenticated gets select grants only, so inserts/updates/deletes from a
-- client connection are denied by privilege before RLS is even consulted).
--
-- source_label / source_version carry attribution for official test standards.
-- NULL source_label means "general conditioning, not an official standard" —
-- clients must render that honestly and never imply a qualification we did
-- not earn (F19: provide general tactical conditioning; label source/version
-- for any official test standard; do not claim qualification).
--
-- program_enrollments are owner-scoped. Enrolling materializes the template
-- into a real public.plans + plan_days tree so the program appears in
-- GET /v1/plans. Enrollment rows are removed by the auth.users delete cascade
-- when the owner is erased, so the deletion worker needs no extra step.

create table public.program_templates (
  id uuid primary key,
  slug text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  title text not null check (char_length(title) between 1 and 120),
  career_area text not null check (career_area in ('military','firefighting','law_enforcement','general_tactical')),
  description text not null default '',
  source_label text check (source_label is null or char_length(source_label) between 1 and 200),
  source_version text check (source_version is null or char_length(source_version) between 1 and 60),
  weeks integer not null check (weeks between 1 and 52),
  level text not null check (level in ('beginner','intermediate','advanced')),
  published boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1
);

create table public.program_days (
  id uuid primary key,
  template_id uuid not null references public.program_templates(id) on delete cascade,
  week integer not null check (week >= 1),
  day_index integer not null check (day_index >= 0),
  title text not null check (char_length(title) between 1 and 80),
  -- [{name, sets, reps, equipment}] — free-form movement names; intentionally
  -- no exercise FK because template entries describe prescriptions, not
  -- catalog exercises. Durations/distances live in the name (e.g. 'Plank 60s').
  exercises jsonb not null default '[]' check (jsonb_typeof(exercises) = 'array'),
  unique (template_id, week, day_index)
);
create index program_days_template on public.program_days (template_id, week, day_index);

create table public.program_enrollments (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  template_id uuid not null references public.program_templates(id),
  plan_id uuid references public.plans(id) on delete set null,
  status text not null default 'active' check (status in ('active','completed','dropped')),
  started_on date not null default current_date,
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id)
);

-- One active enrollment per owner per template; completing or dropping frees
-- the slot so a user can re-enroll later.
create unique index program_enrollments_one_active
  on public.program_enrollments (owner_id, template_id) where status = 'active';
create index program_enrollments_owner on public.program_enrollments (owner_id, created_at desc);

-- ---------- RLS ----------
alter table public.program_templates enable row level security;
alter table public.program_templates force row level security;
alter table public.program_days enable row level security;
alter table public.program_days force row level security;
alter table public.program_enrollments enable row level security;
alter table public.program_enrollments force row level security;

create trigger program_templates_touch before update on public.program_templates
  for each row execute function public.touch_row();
create trigger program_enrollments_touch before update on public.program_enrollments
  for each row execute function public.touch_row();
create trigger program_enrollments_owner_fixed before update on public.program_enrollments
  for each row execute function public.protect_owner();

-- Catalog reads: published rows only; days readable with a published parent.
create policy program_templates_read on public.program_templates for select to authenticated
  using (published);
grant select on public.program_templates to authenticated;

create policy program_days_read on public.program_days for select to authenticated
  using (exists (select 1 from public.program_templates t where t.id = template_id and t.published));
grant select on public.program_days to authenticated;

-- Enrollments: owner-only.
create policy program_enrollments_own on public.program_enrollments for all to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());
grant select, insert, update, delete on public.program_enrollments to authenticated;

-- ---------- seed catalog ----------
-- Honest labeling: the tactical template is explicitly NOT an official test
-- standard (source_label null); the fire template is community-authored
-- inspiration, not the CPAT or any department's official standard.
insert into public.program_templates (id, slug, title, career_area, description, source_label, source_version, weeks, level, published) values
  ('f19a0000-0000-4000-8000-000000000001', 'tactical-conditioning-base', 'Tactical Conditioning Base', 'general_tactical',
   'Four-week general conditioning base for tactical careers: foundational strength, engine work and loaded carries. General conditioning only — not an official test standard.',
   null, null, 4, 'beginner', true),
  ('f19a0000-0000-4000-8000-000000000002', 'fire-service-fitness-foundation', 'Fire Service Fitness Foundation', 'firefighting',
   'Four-week foundation built around common fire-service PT components: stairs, drags, grip and circuit conditioning.',
   'Inspired by common fire-service PT components', 'v1-community', 4, 'beginner', true);

insert into public.program_days (id, template_id, week, day_index, title, exercises)
select gen_random_uuid(), 'f19a0000-0000-4000-8000-000000000001', w, d.day_index, d.title, d.exercises
  from generate_series(1, 4) as w
  join (values
    (0, 'Strength + Core', '[
      {"name":"Goblet Squat","sets":3,"reps":10,"equipment":"dumbbell"},
      {"name":"Push-Up","sets":3,"reps":12,"equipment":"bodyweight"},
      {"name":"Split Squat","sets":3,"reps":8,"equipment":"bodyweight"},
      {"name":"Plank 60s","sets":3,"reps":1,"equipment":"bodyweight"}]'::jsonb),
    (1, 'Engine Builder', '[
      {"name":"Interval Run 200m","sets":6,"reps":1,"equipment":"none"},
      {"name":"Burpee","sets":3,"reps":10,"equipment":"bodyweight"},
      {"name":"Row 500m","sets":3,"reps":1,"equipment":"rower"}]'::jsonb),
    (2, 'Loaded Carry Circuit', '[
      {"name":"Farmer Carry 40m","sets":4,"reps":1,"equipment":"dumbbell"},
      {"name":"Step-Up","sets":3,"reps":10,"equipment":"dumbbell"},
      {"name":"Sandbag Shouldering","sets":4,"reps":5,"equipment":"sandbag"},
      {"name":"Dead Hang","sets":3,"reps":1,"equipment":"pull_up_bar"}]'::jsonb)
  ) as d(day_index, title, exercises) on true;

insert into public.program_days (id, template_id, week, day_index, title, exercises)
select gen_random_uuid(), 'f19a0000-0000-4000-8000-000000000002', w, d.day_index, d.title, d.exercises
  from generate_series(1, 4) as w
  join (values
    (0, 'Stairs + Grip', '[
      {"name":"Stair Climb 5min","sets":4,"reps":1,"equipment":"stairs"},
      {"name":"Dead Hang","sets":3,"reps":1,"equipment":"pull_up_bar"},
      {"name":"Farmer Carry 30m","sets":4,"reps":1,"equipment":"dumbbell"}]'::jsonb),
    (1, 'Drag + Push', '[
      {"name":"Sled or Hose Drag 25m","sets":4,"reps":1,"equipment":"sled"},
      {"name":"Push-Up","sets":4,"reps":10,"equipment":"bodyweight"},
      {"name":"Overhead Press","sets":3,"reps":8,"equipment":"dumbbell"}]'::jsonb),
    (2, 'Circuit Conditioning', '[
      {"name":"Air Squat","sets":4,"reps":15,"equipment":"bodyweight"},
      {"name":"Burpee","sets":3,"reps":10,"equipment":"bodyweight"},
      {"name":"Row 500m","sets":3,"reps":1,"equipment":"rower"},
      {"name":"Plank 60s","sets":3,"reps":1,"equipment":"bodyweight"}]'::jsonb)
  ) as d(day_index, title, exercises) on true;
