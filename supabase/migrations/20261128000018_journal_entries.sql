-- F45: private journal entries. Owner-only RLS. AI summary is optional, consent-gated
-- and stored separately from the user's own text so provenance is never blurred.

create table public.journal_entries (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  local_date date not null,
  body text not null check (char_length(body) between 1 and 10000),
  entry_kind text not null default 'written' check (entry_kind in ('written','dictated')),
  ai_summary text,
  ai_summary_source text check (ai_summary_source is null or ai_summary_source in ('deterministic','ai_assisted','sandbox')),
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id)
);

alter table public.journal_entries enable row level security;
alter table public.journal_entries force row level security;
create trigger journal_entries_touch before update on public.journal_entries for each row execute function public.touch_row();
create trigger journal_entries_owner_fixed before update on public.journal_entries for each row execute function public.protect_owner();
create policy journal_entries_own on public.journal_entries for all to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());
grant select, insert, update, delete on public.journal_entries to authenticated;
