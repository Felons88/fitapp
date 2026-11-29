-- F28: async workout-video review. Clips are private; analysis is a queued job with
-- explicit status. Until a pose-analysis worker exists, requests stay 'queued' and the
-- client must show that honestly — no fabricated observations.

create table public.video_reviews (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  exercise_id uuid references public.exercises(id) on delete set null,
  storage_key text check (storage_key is null or storage_key ~ '^videos/[0-9a-f-]{36}/[0-9a-f-]{36}\.[a-z0-9]+$'),
  duration_seconds int check (duration_seconds is null or duration_seconds between 1 and 600),
  consent_media boolean not null default false check (consent_media),
  status text not null default 'requested' check (status in ('requested','queued','analyzing','completed','failed','cancelled')),
  observations jsonb not null default '[]',
  analysis_source text not null default 'none' check (analysis_source in ('none','on_device_pose','cloud_model')),
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id)
);

alter table public.video_reviews enable row level security;
alter table public.video_reviews force row level security;
create trigger video_reviews_touch before update on public.video_reviews for each row execute function public.touch_row();
create trigger video_reviews_owner_fixed before update on public.video_reviews for each row execute function public.protect_owner();
create policy video_reviews_own on public.video_reviews for all to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());
grant select, insert, update, delete on public.video_reviews to authenticated;
