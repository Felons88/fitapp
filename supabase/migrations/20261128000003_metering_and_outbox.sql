-- ADR-0010 metering and ADR-0008 outbox claiming.

insert into public.tier_limits (tier, meter, monthly_limit) values
  ('free','voice_seconds',0),('free','coach_text_turns',20),('free','food_photo_requests',0),('free','video_review_minutes',0),('free','equipment_scans',3),
  ('pro','voice_seconds',7200),('pro','coach_text_turns',300),('pro','food_photo_requests',60),('pro','video_review_minutes',20),('pro','equipment_scans',30),
  ('elite','voice_seconds',24000),('elite','coach_text_turns',1000),('elite','food_photo_requests',200),('elite','video_review_minutes',60),('elite','equipment_scans',100);

create or replace function public.effective_tier(p_owner uuid) returns text
language sql stable security definer set search_path = public as $$
  select coalesce((select tier from public.entitlements where owner_id = p_owner and (expires_at is null or expires_at > now())), 'free')
$$;
revoke all on function public.effective_tier(uuid) from public, anon, authenticated;

-- Atomically reserve quota; row lock makes concurrent callers unable to overspend.
create or replace function public.reserve_usage(p_meter text, p_amount int) returns int
language plpgsql security definer set search_path = public as $$
declare
  v_owner uuid := auth.uid();
  v_period text := to_char(now() at time zone 'utc', 'YYYY-MM');
  v_limit int; v_row public.usage_ledger;
begin
  if v_owner is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  if p_amount <= 0 then raise exception 'amount must be positive' using errcode = '22023'; end if;
  select monthly_limit into v_limit from public.tier_limits where tier = public.effective_tier(v_owner) and meter = p_meter;
  if v_limit is null then raise exception 'unknown meter' using errcode = '22023'; end if;
  insert into public.usage_ledger (owner_id, meter, period) values (v_owner, p_meter, v_period) on conflict do nothing;
  select * into v_row from public.usage_ledger where owner_id = v_owner and meter = p_meter and period = v_period for update;
  if v_row.reserved + v_row.used + p_amount > v_limit then
    raise exception 'quota exceeded' using errcode = '53400';
  end if;
  update public.usage_ledger set reserved = reserved + p_amount where id = v_row.id;
  return v_limit - (v_row.reserved + v_row.used + p_amount);
end $$;

-- Reconcile a reservation with actual usage (actual may be 0 on provider failure).
create or replace function public.settle_usage(p_meter text, p_reserved int, p_actual int) returns void
language plpgsql security definer set search_path = public as $$
declare v_owner uuid := auth.uid(); v_period text := to_char(now() at time zone 'utc', 'YYYY-MM');
begin
  if v_owner is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  if p_reserved < 0 or p_actual < 0 then raise exception 'negative amount' using errcode = '22023'; end if;
  update public.usage_ledger
     set reserved = greatest(reserved - p_reserved, 0), used = used + p_actual
   where owner_id = v_owner and meter = p_meter and period = v_period;
end $$;

revoke all on function public.reserve_usage(text,int), public.settle_usage(text,int,int) from public, anon;
grant execute on function public.reserve_usage(text,int), public.settle_usage(text,int,int) to authenticated;

-- Outbox claiming with leases (service role / worker only).
create or replace function public.claim_outbox(p_limit int, p_lease_seconds int)
returns setof public.outbox_events
language sql security invoker set search_path = public as $$
  update public.outbox_events e set lease_until = now() + make_interval(secs => p_lease_seconds), attempts = e.attempts + 1
  where e.event_id in (
    select event_id from public.outbox_events
    where processed_at is null and dead_letter_reason is null and (lease_until is null or lease_until < now())
    order by occurred_at limit p_limit for update skip locked)
  returning e.*
$$;
revoke all on function public.claim_outbox(int,int) from public, anon, authenticated;

-- Deletion requests: user may create a tombstone request; the worker performs the steps.
create policy deletion_insert on public.deletion_requests for insert to authenticated
  with check (owner_id = auth.uid() and status = 'tombstoned');
grant insert on public.deletion_requests to authenticated;

create or replace function public.emit_deletion_requested() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.outbox_events (event_type, aggregate_id, aggregate_version, payload)
  values ('privacy.deletion_requested', new.id, 1, jsonb_build_object('owner_id', new.owner_id));
  return new;
end $$;
revoke all on function public.emit_deletion_requested() from public, anon, authenticated;
create trigger deletion_requests_outbox after insert on public.deletion_requests
  for each row execute function public.emit_deletion_requested();

create or replace function public.emit_consent_changed() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not new.granted then
    insert into public.outbox_events (event_type, aggregate_id, aggregate_version, payload)
    values ('consent.revoked', new.id, 1, jsonb_build_object('owner_id', new.owner_id, 'purpose', new.purpose));
  end if;
  return new;
end $$;
revoke all on function public.emit_consent_changed() from public, anon, authenticated;
create trigger consent_events_outbox after insert on public.consent_events
  for each row execute function public.emit_consent_changed();
