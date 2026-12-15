begin;

create or replace function public.kaisa_event_scheduling_clock()
returns timestamptz
language sql stable security invoker set search_path = ''
as $$ select statement_timestamp(); $$;

revoke all on function public.kaisa_event_scheduling_clock() from public, anon, authenticated;
grant execute on function public.kaisa_event_scheduling_clock() to authenticated;

create or replace function kaisa_monitoring_private.enforce_event_manila_schedule()
returns trigger
language plpgsql set search_path = ''
as $$
declare
  v_now timestamptz := statement_timestamp();
  v_schedule_changed boolean;
  v_registration_changed boolean;
  v_opening_changed boolean;
  v_publish boolean;
begin
  if tg_op = 'INSERT' then
    v_schedule_changed := true;
    v_registration_changed := true;
    v_opening_changed := true;
    v_publish := new.status = 'published';
  else
    v_schedule_changed := new.starts_at is distinct from old.starts_at
      or new.ends_at is distinct from old.ends_at;
    v_registration_changed := new.registration_mode is distinct from old.registration_mode
      or new.registration_opens_at is distinct from old.registration_opens_at
      or new.registration_closes_at is distinct from old.registration_closes_at;
    v_opening_changed := new.registration_opens_at is distinct from old.registration_opens_at
      or (new.registration_mode = 'instant' and old.registration_mode is distinct from 'instant');
    v_publish := new.status = 'published' and old.status is distinct from 'published';
  end if;

  if v_schedule_changed or v_publish then
    if new.starts_at is null or (new.starts_at at time zone 'Asia/Manila')::date
      <= (v_now at time zone 'Asia/Manila')::date then
      raise exception 'Events must be scheduled at least one day in advance to allow sufficient preparation time.'
        using errcode = '22023';
    end if;
    if new.ends_at is null or new.ends_at <= new.starts_at then
      raise exception 'The event end time must be after its start time.' using errcode = '22023';
    end if;
  end if;

  if new.registration_mode = 'instant' and (v_schedule_changed or v_registration_changed or v_publish) then
    if new.registration_opens_at is null or new.registration_closes_at is null
      or new.registration_closes_at <= new.registration_opens_at
      or new.registration_closes_at > new.starts_at then
      raise exception 'Registration must close after it opens and no later than the event start.' using errcode = '22023';
    end if;
    if new.registration_closes_at <= v_now then
      raise exception 'Choose a registration closing time in the future.' using errcode = '22023';
    end if;
    if v_opening_changed and new.registration_opens_at < v_now - interval '1 minute' then
      raise exception 'Choose a registration opening time that has not passed.' using errcode = '22023';
    end if;
  end if;

  return new;
end;
$$;

revoke all on function kaisa_monitoring_private.enforce_event_manila_schedule() from public, anon, authenticated;
create trigger kaisa_event_manila_schedule
before insert or update of starts_at, ends_at, registration_mode, registration_opens_at, registration_closes_at, status
on public.kaisa_events for each row execute function kaisa_monitoring_private.enforce_event_manila_schedule();

commit;
