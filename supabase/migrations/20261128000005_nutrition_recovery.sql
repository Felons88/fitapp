-- F33/F35 food and targets, F36 hydration, F38 check-ins.
create table public.nutrition_targets (
  owner_id uuid primary key references auth.users(id) on delete cascade,
  status text not null check (status in ('estimate','refer_professional')),
  kcal int check (kcal is null or kcal between 800 and 6000),
  protein_g int, fat_g int, carbs_g int, bmr int, tdee int,
  method text, inputs jsonb not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1
);

create table public.food_entries (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  local_date date not null,
  description text not null check (char_length(description) between 1 and 160),
  kcal int check (kcal is null or kcal between 0 and 5000),
  protein_g numeric(6,1) check (protein_g is null or protein_g between 0 and 500),
  is_estimate boolean not null default false,
  source text not null check (source in ('manual','camera_estimate','barcode')),
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id)
);
create index food_entries_owner_day on public.food_entries (owner_id, local_date desc);

create table public.water_entries (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  local_date date not null,
  ml integer not null check (ml between 1 and 5000),
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id)
);
create index water_entries_owner_day on public.water_entries (owner_id, local_date desc);

create table public.recovery_checkins (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  local_date date not null,
  sleep_hours numeric(4,2) check (sleep_hours is null or sleep_hours between 0 and 24),
  energy int check (energy is null or energy between 1 and 5),
  soreness int check (soreness is null or soreness between 1 and 5),
  pain_reported boolean not null default false,
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, local_date),
  unique (owner_id, client_operation_id)
);

do $$
declare t text;
begin
  foreach t in array array['nutrition_targets','food_entries','water_entries','recovery_checkins'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    execute format('create trigger %I_touch before update on public.%I for each row execute function public.touch_row()', t, t);
    execute format('create trigger %I_owner_fixed before update on public.%I for each row execute function public.protect_owner()', t, t);
    execute format('create policy %I_own on public.%I for all to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid())', t, t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
  end loop;
  -- targets are server-computed, user-readable only
  execute 'revoke update, delete on public.nutrition_targets from authenticated';
end $$;
