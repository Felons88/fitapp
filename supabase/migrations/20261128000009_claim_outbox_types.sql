-- claim_outbox gains an optional event-type filter so a worker only takes events its consumers handle.
-- Events with no subscriber are left pending instead of being silently marked processed.
create or replace function public.claim_outbox(p_limit int, p_lease_seconds int, p_types text[] default null)
returns setof public.outbox_events
language plpgsql security definer set search_path = public as $$
begin
  return query
    update public.outbox_events e
       set lease_until = now() + make_interval(secs => p_lease_seconds), attempts = e.attempts + 1
     where e.event_id in (
       select event_id from public.outbox_events
        where processed_at is null and dead_letter_reason is null
          and (lease_until is null or lease_until < now())
          and (p_types is null or event_type = any (p_types))
        order by occurred_at
        limit p_limit
        for update skip locked
     )
     returning e.*;
end $$;
revoke all on function public.claim_outbox(int, int, text[]) from public, anon, authenticated;
