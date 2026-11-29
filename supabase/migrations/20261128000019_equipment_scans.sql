-- F15: equipment catalog + user scans. Classification is provisional until a vision
-- provider exists; scans store candidates, the user must confirm before use.

create table public.equipment (
  id uuid primary key,
  slug text not null unique check (slug ~ '^[a-z0-9-]+$'),
  name text not null,
  category text not null check (category in ('free_weight','machine','cable','bodyweight','cardio','accessory')),
  published boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.equipment_scans (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  image_ref text not null check (char_length(image_ref) between 1 and 500),
  candidates jsonb not null default '[]',
  classifier_source text not null default 'sandbox' check (classifier_source in ('sandbox','vision_model')),
  confirmed_equipment_id uuid references public.equipment(id) on delete set null,
  status text not null default 'unconfirmed' check (status in ('unconfirmed','confirmed','rejected')),
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id)
);

alter table public.equipment enable row level security;
alter table public.equipment force row level security;
create policy equipment_read on public.equipment for select to authenticated using (published);
grant select on public.equipment to authenticated;

alter table public.equipment_scans enable row level security;
alter table public.equipment_scans force row level security;
create trigger equipment_scans_touch before update on public.equipment_scans for each row execute function public.touch_row();
create trigger equipment_scans_owner_fixed before update on public.equipment_scans for each row execute function public.protect_owner();
create policy equipment_scans_own on public.equipment_scans for all to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());
grant select, insert, update, delete on public.equipment_scans to authenticated;

insert into public.equipment (id, slug, name, category) values
  (gen_random_uuid(), 'barbell', 'Barbell', 'free_weight'),
  (gen_random_uuid(), 'dumbbell', 'Dumbbell', 'free_weight'),
  (gen_random_uuid(), 'kettlebell', 'Kettlebell', 'free_weight'),
  (gen_random_uuid(), 'bench-flat', 'Flat bench', 'accessory'),
  (gen_random_uuid(), 'rack-squat', 'Squat rack', 'machine'),
  (gen_random_uuid(), 'cable-station', 'Cable station', 'cable'),
  (gen_random_uuid(), 'leg-press', 'Leg press', 'machine'),
  (gen_random_uuid(), 'pull-up-bar', 'Pull-up bar', 'bodyweight'),
  (gen_random_uuid(), 'treadmill', 'Treadmill', 'cardio'),
  (gen_random_uuid(), 'rower', 'Rowing machine', 'cardio');
