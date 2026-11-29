-- F10 personalized AI coaching memory.
--
-- coach_memory stores structured goals/preferences/notes with provenance.
-- 'user_stated' rows are trusted fact; 'ai_inferred' rows can never carry
-- confidence = 1 (they are provisional and must be confirmed, not trusted);
-- 'system_derived' rows come from deterministic aggregates written by services.
--
-- Consent: the consent_events purpose enum gains 'personalization' (the
-- purpose named by the F10 spec). 'coach_memory' remains accepted as an alias
-- so the existing privacy API surface can record the same grant. Routes gate
-- memory writes and AI-read context on the latest granted event across both
-- purpose names; user inspect/edit/delete of their own rows is never blocked.

create table public.coach_memory (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  key text not null check (key ~ '^[a-z][a-z0-9_]{0,63}$'),
  value jsonb not null,
  provenance text not null default 'user_stated' check (provenance in ('user_stated','ai_inferred','system_derived')),
  confidence numeric(4,3) not null default 1 check (confidence between 0 and 1),
  -- which purpose this memory may be served for; 'personalization' = all purposes
  consent_basis text not null default 'personalization' check (consent_basis in ('personalization','coaching','reports','nutrition')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, key),
  -- an AI inference is never certain enough to act on without confirmation
  check (provenance <> 'ai_inferred' or confidence < 1)
);
create index coach_memory_owner on public.coach_memory (owner_id, key);

alter table public.consent_events drop constraint consent_events_purpose_check;
alter table public.consent_events add constraint consent_events_purpose_check
  check (purpose in ('camera_local','voice_cloud','food_photo_cloud','video_cloud','coach_memory','personalization','analytics','trainer_share','wearable_sync'));

alter table public.coach_memory enable row level security;
alter table public.coach_memory force row level security;

create trigger coach_memory_touch before update on public.coach_memory
  for each row execute function public.touch_row();
create trigger coach_memory_owner_fixed before update on public.coach_memory
  for each row execute function public.protect_owner();

-- Owner-only access. Client writes always produce 'user_stated' rows: a user
-- may correct or delete an inferred memory but can never mint one — inferred
-- and derived provenance is written by services under the service role, which
-- bypasses RLS. Editing an inferred row flips it to user_stated fact.
create policy coach_memory_select on public.coach_memory for select to authenticated
  using (owner_id = auth.uid());
create policy coach_memory_insert on public.coach_memory for insert to authenticated
  with check (owner_id = auth.uid() and provenance = 'user_stated');
create policy coach_memory_update on public.coach_memory for update to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid() and provenance = 'user_stated');
create policy coach_memory_delete on public.coach_memory for delete to authenticated
  using (owner_id = auth.uid());
grant select, insert, update, delete on public.coach_memory to authenticated;
