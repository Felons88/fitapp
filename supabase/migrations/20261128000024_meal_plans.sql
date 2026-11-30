-- F34: persisted meal plans. POST /v1/meals/plan composes a day plan in memory;
-- these tables store the plans a client actually kept ('generated' from the
-- planner or 'manual'). targets / items_source are provenance snapshots —
-- the client cannot inflate them later because items are immutable child
-- rows: a revised day is a new meal_plans row with new items, never edits
-- in place (same convention as assessment_results).

create table public.meal_plans (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  local_date date not null,
  source text not null default 'generated' check (source in ('generated','manual')),
  targets jsonb not null default '{}',
  items_source jsonb,
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id)
);
create index meal_plans_owner_day on public.meal_plans (owner_id, local_date desc);

create table public.meal_plan_items (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  plan_id uuid not null references public.meal_plans(id) on delete cascade,
  position integer not null check (position >= 0),
  name text not null check (char_length(name) between 1 and 200),
  kcal numeric check (kcal is null or kcal between 0 and 20000),
  protein_g numeric check (protein_g is null or protein_g between 0 and 2000),
  carbs_g numeric check (carbs_g is null or carbs_g between 0 and 2000),
  fat_g numeric check (fat_g is null or fat_g between 0 and 2000),
  source text not null default 'catalog',
  created_at timestamptz not null default now()
);
create index meal_plan_items_plan on public.meal_plan_items (plan_id, position);

alter table public.meal_plans enable row level security;
alter table public.meal_plans force row level security;
alter table public.meal_plan_items enable row level security;
alter table public.meal_plan_items force row level security;

create trigger meal_plans_touch before update on public.meal_plans for each row execute function public.touch_row();
create trigger meal_plans_owner_fixed before update on public.meal_plans for each row execute function public.protect_owner();
create trigger meal_plan_items_owner_fixed before update on public.meal_plan_items for each row execute function public.protect_owner();

create policy meal_plans_own on public.meal_plans for all to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());
grant select, insert, delete on public.meal_plans to authenticated;

create policy meal_plan_items_own on public.meal_plan_items for all to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());
grant select, insert, delete on public.meal_plan_items to authenticated;
