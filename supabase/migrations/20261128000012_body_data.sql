-- F27 body measurements and F25 private progress photos.
-- Units are stored with each row (server-derived from profiles.unit_system at write time,
-- never client-supplied); graphs normalize at read time. Photo rows are metadata only —
-- no public bucket; object bytes live under photos/{owner_id}/{uuid} when storage exists.

create table public.body_measurements (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  measured_on date not null,
  kind text not null check (kind in ('weight','waist','chest','hip','thigh','arm','neck','bodyfat_pct')),
  value numeric(8,2) not null check (value > 0 and value <= 1500),
  unit text not null check (unit in ('kg','lb','cm','in','pct')),
  notes text check (notes is null or char_length(notes) <= 500),
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id),
  -- kind/unit pairing: weight in kg|lb, bodyfat_pct in pct, circumferences in cm|in
  check (
    (kind = 'weight' and unit in ('kg','lb'))
    or (kind = 'bodyfat_pct' and unit = 'pct')
    or (kind not in ('weight','bodyfat_pct') and unit in ('cm','in'))
  ),
  check (kind <> 'bodyfat_pct' or value <= 70)
);
create index body_measurements_owner_kind on public.body_measurements (owner_id, kind, measured_on desc);
create index body_measurements_owner_day on public.body_measurements (owner_id, measured_on desc);

create table public.progress_photos (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  taken_on date not null,
  storage_key text check (storage_key is null or storage_key ~ '^photos/[0-9a-fA-F-]{36}/[0-9a-fA-F-]{36}$'),
  status text not null default 'pending_upload' check (status in ('pending_upload','uploaded')),
  visibility text not null default 'private' check (visibility = 'private'),
  width integer check (width is null or width between 1 and 20000),
  height integer check (height is null or height between 1 and 20000),
  caption text check (caption is null or char_length(caption) <= 200),
  -- true when the row was completed via the labeled sandbox storage adapter; never trusted as production
  is_sandbox boolean not null default false,
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id),
  check (status = 'pending_upload' or storage_key is not null)
);
create index progress_photos_owner_day on public.progress_photos (owner_id, taken_on desc);

do $$
declare t text;
begin
  foreach t in array array['body_measurements','progress_photos'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    execute format('create trigger %I_touch before update on public.%I for each row execute function public.touch_row()', t, t);
    execute format('create trigger %I_owner_fixed before update on public.%I for each row execute function public.protect_owner()', t, t);
    execute format('create policy %I_own on public.%I for all to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid())', t, t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
  end loop;
end $$;
