begin;
create extension if not exists btree_gist with schema extensions;
set local search_path = pg_catalog, public, extensions;

-- Preserve pre-existing overlaps without modifying either booking. Only the
-- affected rows need a marker. The validation trigger checks ALL published
-- bookings, including marked ones, before the exclusion constraint runs.
lock table public.kaisa_events in access exclusive mode;
alter table public.kaisa_events add column legacy_venue_overlap boolean not null default false;
update public.kaisa_events a set legacy_venue_overlap = true
where a.status = 'published' and exists (
  select 1 from public.kaisa_events b
  where b.id <> a.id and b.status = 'published'
    and lower(btrim(a.location)) = lower(btrim(b.location))
    and a.starts_at < b.ends_at and b.starts_at < a.ends_at
);

-- Concurrent new or changed bookings remain subject to the exclusion constraint.
alter table public.kaisa_events add constraint kaisa_venue_reservation
  exclude using gist (
    (lower(btrim(location))) with =,
    tstzrange(starts_at, ends_at, '[)') with &&
  ) where (status = 'published' and not legacy_venue_overlap);

create function public.kaisa_admin_venue_available(
  p_organization_id uuid, p_event_id uuid, p_location text,
  p_starts timestamptz, p_ends timestamptz
) returns boolean language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not coalesce(public.kaisa_admin_is_allowed(p_organization_id),false)
     or (p_event_id is not null and not exists (
       select 1 from public.kaisa_event_checkin_sessions
       where organization_id = p_organization_id and event_id = p_event_id
     )) then
    raise exception 'Unauthorized' using errcode = '42501';
  end if;
  if nullif(btrim(p_location),'') is null or length(p_location)>250
     or p_starts is null or p_ends is null or p_ends <= p_starts then
    raise exception 'Invalid venue or schedule' using errcode = '22023';
  end if;
  return not exists (
    select 1 from public.kaisa_events e
    where e.status = 'published' and e.id is distinct from p_event_id
      and lower(btrim(e.location)) = lower(btrim(p_location))
      and tstzrange(e.starts_at,e.ends_at,'[)') && tstzrange(p_starts,p_ends,'[)')
  );
end $$;
revoke all on function public.kaisa_admin_venue_available(uuid,uuid,text,timestamptz,timestamptz) from public, anon;
grant execute on function public.kaisa_admin_venue_available(uuid,uuid,text,timestamptz,timestamptz) to authenticated;

create function public.kaisa_validate_event_reservation() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' then
    -- A hold or cancellation releases the reservation without changing the schedule.
    -- Recheck the slot on activation and on any actual venue or time change.
    if new.starts_at is not distinct from old.starts_at
       and new.ends_at is not distinct from old.ends_at
       and new.location is not distinct from old.location
       and not (new.status = 'published' and old.status <> 'published') then
      new.legacy_venue_overlap := old.legacy_venue_overlap;
      return new;
    end if;
  end if;
  -- New bookings, rescheduling and activation cannot inherit the marker.
  new.legacy_venue_overlap := false;
  if new.ends_at <= new.starts_at or nullif(btrim(new.location),'') is null
     or (new.starts_at at time zone 'Asia/Manila')::date <= (now() at time zone 'Asia/Manila')::date then
    raise exception 'KAISA_INVALID_EVENT_SCHEDULE' using errcode = '22023';
  end if;
  if exists (select 1 from public.kaisa_events e where e.id <> new.id
    and e.status = 'published' and lower(btrim(e.location)) = lower(btrim(new.location))
    and e.starts_at < new.ends_at and new.starts_at < e.ends_at) then
    raise exception 'KAISA_VENUE_RESERVED' using errcode = '23P01';
  end if;
  return new;
end $$;
revoke all on function public.kaisa_validate_event_reservation() from public,anon,authenticated;
create trigger kaisa_validate_event_reservation before insert or update of starts_at,ends_at,location,status,legacy_venue_overlap
on public.kaisa_events for each row execute function public.kaisa_validate_event_reservation();
commit;
