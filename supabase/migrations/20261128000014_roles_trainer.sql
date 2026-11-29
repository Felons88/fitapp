-- F49 trainer portal, F50 SaaS administration center.
-- user_roles holds least-privilege grants (member is the implicit baseline; only
-- elevated roles are stored). Clients read their own roles; writes are service-role
-- only and every grant/revoke flows through public.admin_set_role (audited).
-- trainer_clients models trainer-requested, client-accepted delegation. Private
-- media (progress_photos, body_measurements) is NEVER exposed to trainers; the
-- per-link share_details flag only gates per-session detail vs aggregate counts.

create table public.user_roles (
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('member','trainer','admin','support')),
  granted_by uuid references auth.users(id),
  granted_at timestamptz not null default now(),
  primary key (user_id, role)
);

create table public.trainer_clients (
  id uuid primary key,
  trainer_id uuid not null references auth.users(id) on delete cascade,
  client_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending','active','ended')),
  -- client consent flag: false => trainer sees aggregate counts only;
  -- true => also per-session detail. Never photos or body measurements.
  share_details boolean not null default false,
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (trainer_id, client_operation_id),
  check (trainer_id <> client_id)
);
-- at most one live link per trainer/client pair; ended links are terminal history
create unique index trainer_clients_live on public.trainer_clients (trainer_id, client_id)
  where status in ('pending','active');
create index trainer_clients_client on public.trainer_clients (client_id, status);

-- ---------- transition guard ----------
create or replace function public.trainer_client_transition() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.trainer_id is distinct from old.trainer_id or new.client_id is distinct from old.client_id then
    raise exception 'trainer_clients parties are immutable' using errcode = '42501';
  end if;
  if new.client_operation_id is distinct from old.client_operation_id then
    raise exception 'client_operation_id is immutable' using errcode = '42501';
  end if;
  -- share_details is the client's consent flag; only the client may change it
  if new.share_details is distinct from old.share_details and auth.uid() <> old.client_id then
    raise exception 'only the client controls share_details' using errcode = '42501';
  end if;
  if new.status is distinct from old.status then
    if old.status = 'pending' and new.status = 'active' and auth.uid() = old.client_id then
      null;                                                        -- client accepts the invite
    elsif old.status in ('pending','active') and new.status = 'ended'
          and auth.uid() in (old.trainer_id, old.client_id) then
      null;                                                        -- either party ends/declines
    else
      raise exception 'invalid trainer link transition' using errcode = '22023';
    end if;
  end if;
  return new;
end $$;

create trigger trainer_clients_touch before update on public.trainer_clients
  for each row execute function public.touch_row();
create trigger trainer_clients_transition before update on public.trainer_clients
  for each row execute function public.trainer_client_transition();
revoke all on function public.trainer_client_transition() from public, anon, authenticated;

-- ---------- helpers (security definer: scoped predicates only) ----------
-- has_role reads user_roles as the function owner so RLS cannot be bypassed by a
-- client-supplied JWT or payload; the caller can never inject the checked uid via
-- HTTP because routes pass auth.uid() only.
create or replace function public.has_role(p_user uuid, p_role text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.user_roles where user_id = p_user and role = p_role);
$$;

-- F49: aggregate client summary for the linked trainer while the link is active.
-- Counts only unless the client enabled share_details; body measurements and
-- progress photos are out of scope entirely (no access path exists).
create or replace function public.trainer_client_summary(p_link uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_link public.trainer_clients%rowtype;
        v_streak int;
begin
  select * into v_link from public.trainer_clients where id = p_link;
  if not found or v_link.trainer_id <> auth.uid() or v_link.status <> 'active' then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  -- consecutive-day streak ending at the client's most recent workout day
  with days as (
    select distinct started_at::date as d from public.workout_sessions where owner_id = v_link.client_id
  ), islands as (
    select d, d - (row_number() over (order by d))::int as grp from days
  )
  select count(*)::int into v_streak from islands
   where grp = (select grp from islands order by d desc limit 1);
  return jsonb_build_object(
    'client_id', v_link.client_id,
    'share_details', v_link.share_details,
    'workouts_30d', (select count(*)::int from public.workout_sessions
                      where owner_id = v_link.client_id and started_at >= now() - interval '30 days'),
    'last_active_at', (select max(started_at) from public.workout_sessions where owner_id = v_link.client_id),
    'current_streak_days', coalesce(v_streak, 0),
    'recent_sessions', case when v_link.share_details then coalesce((
       select jsonb_agg(jsonb_build_object('id', s.id, 'title', s.title, 'status', s.status,
                                           'started_at', s.started_at, 'ended_at', s.ended_at)
                        order by s.started_at desc)
         from (select id, title, status, started_at, ended_at from public.workout_sessions
                where owner_id = v_link.client_id order by started_at desc limit 10) s), '[]'::jsonb)
                            else '[]'::jsonb end);
end $$;

-- ---------- F50 admin RPCs (security definer; each re-checks the admin grant) ----------
-- These deliberately project operational fields only. There is intentionally no
-- RPC that returns progress_photos, body_measurements, rep_events or food data.

create or replace function public.admin_users(p_page int, p_page_size int) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_total int; v_users jsonb;
begin
  if not public.has_role(auth.uid(), 'admin') then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  select count(*)::int into v_total from auth.users;
  select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'email', u.email, 'created_at', u.created_at, 'tier', u.tier)
                            order by u.created_at), '[]'::jsonb)
    into v_users
    from (select a.id, a.email, a.created_at,
                 case when e.expires_at is null or e.expires_at > now() then coalesce(e.tier, 'free') else 'free' end as tier
            from auth.users a left join public.entitlements e on e.owner_id = a.id
           order by a.created_at offset greatest(p_page - 1, 0) * p_page_size limit p_page_size) u;
  return jsonb_build_object('users', v_users, 'total', v_total, 'page', p_page, 'page_size', p_page_size);
end $$;

create or replace function public.admin_user_detail(p_user uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_user record;
begin
  if not public.has_role(auth.uid(), 'admin') then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  select id, email, created_at into v_user from auth.users where id = p_user;
  if not found then raise exception 'user not found' using errcode = 'P0002'; end if;
  return jsonb_build_object(
    'id', v_user.id,
    'email', v_user.email,
    'created_at', v_user.created_at,
    'roles', (select coalesce(jsonb_agg(role order by role), '[]'::jsonb) from public.user_roles where user_id = p_user),
    'profile', (select jsonb_build_object('display_name', p.display_name, 'unit_system', p.unit_system)
                  from public.profiles p where p.owner_id = p_user),
    'entitlement', (select jsonb_build_object(
                      'tier', case when e.expires_at is null or e.expires_at > now() then e.tier else 'free' end,
                      'source', e.source, 'expires_at', e.expires_at)
                    from public.entitlements e where e.owner_id = p_user),
    'deletion', (select jsonb_build_object('status', d.status, 'requested_at', d.requested_at, 'completed_at', d.completed_at)
                   from public.deletion_requests d where d.owner_id = p_user order by d.requested_at desc limit 1));
end $$;

create or replace function public.admin_audit_log(p_limit int) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_role(auth.uid(), 'admin') then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'actor_id', a.actor_id, 'action', a.action,
                                                       'target', a.target, 'detail', a.detail, 'created_at', a.created_at)
                                    order by a.id desc)
                     from (select * from public.audit_log order by id desc limit least(p_limit, 200)) a), '[]'::jsonb);
end $$;

create or replace function public.admin_deletions() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_role(auth.uid(), 'admin') then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'owner_id', d.owner_id, 'status', d.status,
                                                       'requested_at', d.requested_at, 'completed_at', d.completed_at)
                                    order by d.requested_at desc)
                     from (select * from public.deletion_requests order by requested_at desc limit 200) d), '[]'::jsonb);
end $$;

create or replace function public.admin_stats() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_tiers jsonb;
begin
  if not public.has_role(auth.uid(), 'admin') then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  select coalesce(jsonb_object_agg(tier, n), '{}'::jsonb) into v_tiers from (
    select (case when e.expires_at is null or e.expires_at > now() then coalesce(e.tier, 'free') else 'free' end) as tier,
           count(*)::int as n
      from auth.users a left join public.entitlements e on e.owner_id = a.id
     group by 1) t;
  return jsonb_build_object(
    'users_total', (select count(*)::int from auth.users),
    'users_by_tier', v_tiers,
    'workouts_last_30d', (select count(*)::int from public.workout_sessions where started_at >= now() - interval '30 days'));
end $$;

-- Grants/revokes a role. Every call appends an audit_log row. The last admin
-- cannot demote itself (self-lockout guard).
create or replace function public.admin_set_role(p_target uuid, p_role text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_role(auth.uid(), 'admin') then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if p_role not in ('member','trainer','admin','support') then
    raise exception 'invalid role' using errcode = '22023';
  end if;
  if not exists (select 1 from auth.users where id = p_target) then
    raise exception 'user not found' using errcode = 'P0002';
  end if;
  if p_target = auth.uid() and p_role <> 'admin'
     and (select count(*) from public.user_roles where role = 'admin') <= 1 then
    raise exception 'cannot remove the last admin' using errcode = '55000';
  end if;
  if p_role = 'member' then
    delete from public.user_roles where user_id = p_target;
    insert into public.audit_log (actor_id, action, target, detail)
      values (auth.uid(), 'role.revoke', p_target::text, jsonb_build_object('to', 'member'));
  else
    insert into public.user_roles (user_id, role, granted_by) values (p_target, p_role, auth.uid())
      on conflict (user_id, role) do update set granted_by = excluded.granted_by, granted_at = now();
    insert into public.audit_log (actor_id, action, target, detail)
      values (auth.uid(), 'role.grant', p_target::text, jsonb_build_object('role', p_role));
  end if;
  return jsonb_build_object('user_id', p_target,
    'roles', (select coalesce(jsonb_agg(role order by role), '[]'::jsonb) from public.user_roles where user_id = p_target));
end $$;

revoke all on function public.has_role(uuid, text), public.trainer_client_summary(uuid),
  public.admin_users(int, int), public.admin_user_detail(uuid), public.admin_audit_log(int),
  public.admin_deletions(), public.admin_stats(), public.admin_set_role(uuid, text) from public, anon;
grant execute on function public.has_role(uuid, text), public.trainer_client_summary(uuid),
  public.admin_users(int, int), public.admin_user_detail(uuid), public.admin_audit_log(int),
  public.admin_deletions(), public.admin_stats(), public.admin_set_role(uuid, text) to authenticated;

-- ---------- RLS ----------
alter table public.user_roles enable row level security;
alter table public.user_roles force row level security;
alter table public.trainer_clients enable row level security;
alter table public.trainer_clients force row level security;

-- roles: self-readable; no client write path (grants via admin_set_role only)
create policy user_roles_read on public.user_roles for select to authenticated
  using (user_id = auth.uid());
grant select on public.user_roles to authenticated;

-- trainer_clients: both parties read; only a real trainer opens a pending link;
-- updates are scoped to the two parties and constrained by the transition trigger.
create policy trainer_clients_select on public.trainer_clients for select to authenticated
  using (auth.uid() in (trainer_id, client_id));
create policy trainer_clients_insert on public.trainer_clients for insert to authenticated
  with check (trainer_id = auth.uid() and status = 'pending' and share_details = false
              and public.has_role(auth.uid(), 'trainer'));
create policy trainer_clients_update on public.trainer_clients for update to authenticated
  using (auth.uid() in (trainer_id, client_id))
  with check (auth.uid() in (trainer_id, client_id));
grant select, insert, update on public.trainer_clients to authenticated;
