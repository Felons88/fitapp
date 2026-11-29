-- F43 friendships/profile sharing, F46 challenges.
-- Friendship rows are visible to BOTH members; owner_id is always the requester.
-- A blocked pair is hidden from the blocked member but stays visible to the blocker.

create table public.friendship_pairs (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  friend_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending','accepted','declined','revoked','blocked')),
  blocked_by uuid references auth.users(id),
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id),
  check (owner_id <> friend_id),
  check (status <> 'blocked' or blocked_by is not null)
);
-- at most one live pair between two users; declined/revoked pairs are terminal history
-- and do not block a fresh request row.
create unique index friendship_pairs_live on public.friendship_pairs
  (least(owner_id, friend_id), greatest(owner_id, friend_id))
  where status in ('pending','accepted','blocked');
create index friendship_pairs_friend on public.friendship_pairs (friend_id, status);

create table public.profile_visibility (
  owner_id uuid primary key references auth.users(id) on delete cascade,
  visibility text not null default 'private' check (visibility in ('private','friends')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1
);

create table public.challenges (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  title text not null check (char_length(title) between 1 and 120),
  goal_type text not null check (goal_type in ('sessions','reps')),
  goal_target integer not null check (goal_target between 1 and 1000000),
  join_policy text not null check (join_policy in ('invite','friends')),
  status text not null default 'active' check (status in ('active','ended')),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  client_operation_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  unique (owner_id, client_operation_id),
  check (ends_at > starts_at)
);

-- owner_id is the member; the challenge owner writes 'invited' rows for invitees.
create table public.challenge_members (
  challenge_id uuid not null references public.challenges(id) on delete cascade,
  owner_id uuid not null references auth.users(id) on delete cascade,
  status text not null check (status in ('invited','joined','left')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  primary key (challenge_id, owner_id)
);

-- ---------- transition guards ----------
create or replace function public.friendship_transition() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.friend_id is distinct from old.friend_id then
    raise exception 'friend_id is immutable' using errcode = '42501';
  end if;
  if new.status is distinct from old.status then
    if old.status = 'pending' and new.status in ('accepted','declined') and auth.uid() = old.friend_id then
      null;                                                     -- recipient responds
    elsif old.status in ('pending','accepted') and new.status = 'blocked'
          and new.blocked_by = auth.uid() then
      null;                                                     -- either member blocks
    elsif old.status = 'accepted' and new.status = 'revoked'
          and auth.uid() in (old.owner_id, old.friend_id) then
      null;                                                     -- either member unfriends
    else
      raise exception 'invalid friendship transition' using errcode = '22023';
    end if;
  end if;
  return new;
end $$;

create or replace function public.challenge_member_transition() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.challenge_id is distinct from old.challenge_id then
    raise exception 'challenge_id is immutable' using errcode = '42501';
  end if;
  if new.status is distinct from old.status
     and not (old.status = 'invited' and new.status in ('joined','left')
           or old.status = 'joined' and new.status = 'left') then
    raise exception 'invalid membership transition' using errcode = '22023';
  end if;
  return new;
end $$;

create trigger friendship_pairs_transition before update on public.friendship_pairs
  for each row execute function public.friendship_transition();
create trigger challenge_members_transition before update on public.challenge_members
  for each row execute function public.challenge_member_transition();
revoke all on function public.friendship_transition(), public.challenge_member_transition() from public, anon, authenticated;

-- ---------- helpers (security definer: scoped cross-user predicates only) ----------
create or replace function public.is_friend(p_other uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.friendship_pairs
     where status = 'accepted'
       and ((owner_id = auth.uid() and friend_id = p_other)
         or (owner_id = p_other and friend_id = auth.uid())));
$$;

create or replace function public.is_challenge_member(p_challenge uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.challenge_members
     where challenge_id = p_challenge and owner_id = auth.uid() and status in ('invited','joined'));
$$;

-- F43: a friend's activity is exposed only while the pair is accepted AND the
-- friend opted into friends-level visibility. Anything else is denied.
create or replace function public.friend_activity(p_friend uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_vis text;
begin
  if not public.is_friend(p_friend) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  select visibility into v_vis from public.profile_visibility where owner_id = p_friend;
  if coalesce(v_vis, 'private') <> 'friends' then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'friend_id', p_friend,
    'completed_sessions', (select count(*)::int from public.workout_sessions
                            where owner_id = p_friend and status = 'completed'),
    'recent_sessions', coalesce((
       select jsonb_agg(jsonb_build_object('id', s.id, 'title', s.title, 'status', s.status,
                                           'started_at', s.started_at, 'ended_at', s.ended_at)
                        order by s.started_at desc)
         from (select id, title, status, started_at, ended_at from public.workout_sessions
                where owner_id = p_friend order by started_at desc limit 20) s), '[]'::jsonb));
end $$;

-- F46: deterministic progress from real logged data; joined members and the
-- owner only. Non-members get nothing (permission denied, no metadata leak).
create or replace function public.challenge_progress(p_challenge uuid)
returns table (member_id uuid, value bigint)
language plpgsql stable security definer set search_path = public as $$
declare v_ch public.challenges%rowtype;
begin
  select * into v_ch from public.challenges where id = p_challenge;
  if not found then raise exception 'challenge not found' using errcode = 'P0002'; end if;
  if v_ch.owner_id <> auth.uid() and not exists (
    select 1 from public.challenge_members m
     where m.challenge_id = p_challenge and m.owner_id = auth.uid() and m.status = 'joined'
  ) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if v_ch.goal_type = 'sessions' then
    return query
      select m.owner_id, coalesce((select count(*) from public.workout_sessions s
        where s.owner_id = m.owner_id and s.status = 'completed'
          and s.started_at >= v_ch.starts_at and s.started_at < v_ch.ends_at), 0)::bigint
        from public.challenge_members m
       where m.challenge_id = p_challenge and m.status = 'joined'
       order by m.owner_id;
  else
    return query
      select m.owner_id, coalesce((select sum(s.reps) from public.workout_sets s
        where s.owner_id = m.owner_id
          and s.performed_at >= v_ch.starts_at and s.performed_at < v_ch.ends_at), 0)::bigint
        from public.challenge_members m
       where m.challenge_id = p_challenge and m.status = 'joined'
       order by m.owner_id;
  end if;
end $$;

revoke all on function public.is_friend(uuid), public.is_challenge_member(uuid),
  public.friend_activity(uuid), public.challenge_progress(uuid) from public, anon;
grant execute on function public.is_friend(uuid), public.is_challenge_member(uuid),
  public.friend_activity(uuid), public.challenge_progress(uuid) to authenticated;

-- ---------- RLS: enable + force everywhere, grants, then policies ----------
do $$
declare t text;
begin
  foreach t in array array['friendship_pairs','profile_visibility','challenges','challenge_members'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    execute format('create trigger %I_touch before update on public.%I for each row execute function public.touch_row()', t, t);
    execute format('create trigger %I_owner_fixed before update on public.%I for each row execute function public.protect_owner()', t, t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
  end loop;
end $$;

-- F43: both members see the pair, except a blocked pair is visible only to the blocker.
create policy friendship_select on public.friendship_pairs for select to authenticated
  using (auth.uid() in (owner_id, friend_id) and (status <> 'blocked' or blocked_by = auth.uid()));
create policy friendship_insert on public.friendship_pairs for insert to authenticated
  with check (owner_id = auth.uid() and status = 'pending' and blocked_by is null);
create policy friendship_update on public.friendship_pairs for update to authenticated
  using (auth.uid() in (owner_id, friend_id) and (status <> 'blocked' or blocked_by = auth.uid()))
  with check (auth.uid() in (owner_id, friend_id));

create policy profile_visibility_own on public.profile_visibility for all to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());

-- F46: owner, invitees/members, and (for open challenges) the owner's friends can read.
create policy challenges_select on public.challenges for select to authenticated
  using (owner_id = auth.uid() or public.is_challenge_member(id)
         or (status = 'active' and join_policy = 'friends' and public.is_friend(owner_id)));
create policy challenges_insert on public.challenges for insert to authenticated
  with check (owner_id = auth.uid() and status = 'active');
create policy challenges_update on public.challenges for update to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());

create policy members_select on public.challenge_members for select to authenticated
  using (owner_id = auth.uid() or public.is_challenge_member(challenge_id)
         or exists (select 1 from public.challenges c
                     where c.id = challenge_members.challenge_id and c.owner_id = auth.uid()));
create policy members_insert on public.challenge_members for insert to authenticated
  with check (exists (select 1 from public.challenges c
    where c.id = challenge_members.challenge_id and c.status = 'active'
      and ((c.owner_id = auth.uid()
              and (challenge_members.owner_id = auth.uid() or challenge_members.status = 'invited'))
        or (challenge_members.owner_id = auth.uid() and challenge_members.status = 'joined'
            and c.join_policy = 'friends' and public.is_friend(c.owner_id)))));
create policy members_update on public.challenge_members for update to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());
