-- F44 smart notifications: device tokens, preference center, scheduled deliveries, send log.
-- scheduled_notifications and notification_sends are server-written; clients read only
-- their own rows and write exclusively through schedule_notification (security definer).

create table public.device_tokens (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  platform text not null check (platform in ('fcm','apns','web')),
  token text not null check (char_length(token) between 1 and 512),
  registered_at timestamptz not null default now(),
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, token)
);
create index device_tokens_owner_active on public.device_tokens (owner_id) where revoked_at is null;

-- allowed category keys; values must be booleans
create or replace function public.notification_categories_ok(p jsonb) returns boolean
language sql immutable set search_path = public as $$
  select jsonb_typeof(p) = 'object' and not exists (
    select 1 from jsonb_each(p) e
     where e.key not in ('workout_reminders','recovery_reminders','hydration_reminders','weekly_report',
                         'prs','achievements','challenge_updates','friend_activity','security')
        or jsonb_typeof(e.value) <> 'boolean');
$$;

create table public.notification_preferences (
  owner_id uuid primary key references auth.users(id) on delete cascade,
  categories jsonb not null default '{"workout_reminders":true,"recovery_reminders":true,"hydration_reminders":true,"weekly_report":true,"prs":true,"achievements":true,"challenge_updates":true,"friend_activity":true,"security":true}'::jsonb,
  quiet_hours jsonb, -- {"start":"HH:MM","end":"HH:MM"} in the owner's timezone; null = none
  timezone text not null default 'UTC',
  push_enabled boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  check (public.notification_categories_ok(categories)),
  check (quiet_hours is null or (jsonb_typeof(quiet_hours) = 'object'
    and (quiet_hours->>'start') ~ '^([01]\d|2[0-3]):[0-5]\d$'
    and (quiet_hours->>'end') ~ '^([01]\d|2[0-3]):[0-5]\d$'))
);

create table public.scheduled_notifications (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  category text not null check (category in ('workout_reminders','recovery_reminders','hydration_reminders','weekly_report','prs','achievements','challenge_updates','friend_activity','security')),
  send_at timestamptz not null,
  title text not null check (char_length(title) between 1 and 200),
  body text not null default '' check (char_length(body) <= 1000),
  data jsonb not null default '{}' check (jsonb_typeof(data) = 'object'),
  status text not null default 'pending' check (status in ('pending','sent','failed','skipped_pref','skipped_quiet')),
  dedupe_key text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, dedupe_key)
);
create index scheduled_notifications_due on public.scheduled_notifications (send_at) where status = 'pending';
create index scheduled_notifications_owner_time on public.scheduled_notifications (owner_id, send_at desc);

create table public.notification_sends (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  scheduled_id uuid references public.scheduled_notifications(id) on delete set null,
  provider text not null,
  provider_id text,
  sent_at timestamptz not null default now(),
  outcome text not null check (outcome in ('delivered','sent','failed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1
);
create index notification_sends_owner_time on public.notification_sends (owner_id, sent_at desc);

-- ---------- scheduling (security definer: only server-side write path) ----------
-- Checks the stored category preference (and push_enabled) and either stores the
-- notification as pending or as an already-skipped 'skipped_pref' row. Quiet hours do
-- NOT block scheduling — the dispatcher decides at send time using the stored timezone.
-- dedupe_key makes repeats (e.g. weekly report 'wr-2026-49') no-ops per owner.
create or replace function public.schedule_notification(
  p_owner uuid, p_category text, p_send_at timestamptz, p_title text, p_body text,
  p_data jsonb, p_dedupe text
) returns public.scheduled_notifications
language plpgsql security definer set search_path = public as $$
declare
  v_row public.scheduled_notifications;
  v_cat_on boolean := true;
  v_push_on boolean := true;
begin
  -- authenticated callers may only schedule for themselves; the service role
  -- (no JWT claims) may schedule for anyone.
  if auth.uid() is not null and p_owner is distinct from auth.uid() then
    raise exception 'not permitted' using errcode = '42501';
  end if;

  if p_dedupe is not null then
    select * into v_row from public.scheduled_notifications
     where owner_id = p_owner and dedupe_key = p_dedupe;
    if found then return v_row; end if;
  end if;

  select coalesce((categories ->> p_category)::boolean, true),
         coalesce(push_enabled, true)
    into v_cat_on, v_push_on
    from public.notification_preferences where owner_id = p_owner;
  -- no preferences row yet => everything defaults to enabled
  v_cat_on := coalesce(v_cat_on, true);
  v_push_on := coalesce(v_push_on, true);

  insert into public.scheduled_notifications (owner_id, category, send_at, title, body, data, status, dedupe_key)
  values (p_owner, p_category, p_send_at, p_title, p_body, coalesce(p_data, '{}'::jsonb),
          case when v_cat_on and v_push_on then 'pending' else 'skipped_pref' end,
          p_dedupe)
  on conflict (owner_id, dedupe_key) do nothing
  returning * into v_row;

  if v_row.id is null and p_dedupe is not null then
    select * into v_row from public.scheduled_notifications
     where owner_id = p_owner and dedupe_key = p_dedupe;
  end if;
  return v_row;
end $$;
revoke all on function public.schedule_notification(uuid,text,timestamptz,text,text,jsonb,text),
  public.notification_categories_ok(jsonb) from public, anon;
grant execute on function public.schedule_notification(uuid,text,timestamptz,text,text,jsonb,text) to authenticated;

-- ---------- RLS: enable + force everywhere, grants, then policies ----------
do $$
declare t text;
begin
  foreach t in array array['device_tokens','notification_preferences','scheduled_notifications','notification_sends'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    execute format('create trigger %I_touch before update on public.%I for each row execute function public.touch_row()', t, t);
    execute format('create trigger %I_owner_fixed before update on public.%I for each row execute function public.protect_owner()', t, t);
  end loop;
  foreach t in array array['device_tokens','notification_preferences'] loop
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
  end loop;
  foreach t in array array['scheduled_notifications','notification_sends'] loop
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;

create policy device_tokens_own on public.device_tokens for all to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());
create policy notification_preferences_own on public.notification_preferences for all to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());
create policy scheduled_notifications_read on public.scheduled_notifications for select to authenticated
  using (owner_id = auth.uid());
create policy notification_sends_read on public.notification_sends for select to authenticated
  using (owner_id = auth.uid());
