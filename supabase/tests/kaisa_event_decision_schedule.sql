-- Disposable local database only. Start at the pre-scheduling schema with
-- event management, organization permissions, audit and attendance installed.
-- Seed historical rows before installing the scheduling rules, as in production.
begin;
create temp table event_fixture as
select gen_random_uuid() as id, kind,
  case when kind in ('past','ongoing','direct') then now()-interval '2 hours'
       else now()+interval '5 days' end as starts_at,
  case when kind='past' then now()-interval '1 hour'
       when kind in ('ongoing','direct') then now()+interval '1 hour'
       else now()+interval '6 days' end as ends_at
from unnest(array['past','ongoing','direct','overlap A','overlap B']) kind;

insert into public.kaisa_events(id,title,organization_name,location,starts_at,ends_at,
  capacity,status,registration_opens_at,registration_closes_at)
select id,kind,'Test organization',case when kind like 'overlap%' then 'Shared venue' else id::text end,
  starts_at,ends_at,10,'published',now()-interval '1 day',starts_at
from event_fixture;
commit;

\ir ../migrations/20261215090825_kaisa_event_manila_scheduling.sql
\ir ../migrations/20261226090000_kaisa_venue_reservations.sql
\ir ../migrations/20261228090000_kaisa_event_holds.sql

begin;
do $$
declare
  ops uuid := gen_random_uuid();
  resident uuid := gen_random_uuid();
  evt uuid := (select id from event_fixture where kind='ongoing');
  direct uuid := (select id from event_fixture where kind='direct');
  past uuid := (select id from event_fixture where kind='past');
  booked uuid := (select id from event_fixture where kind='overlap A');
  original jsonb;
begin
  insert into auth.users(id,raw_app_meta_data) values
    (ops,'{"is_super_admin":true,"kaisa_lgu_role":"lgu_operations_admin"}'),(resident,'{}');
  perform set_config('request.jwt.claim.sub',ops::text,true);
  insert into public.kaisa_event_registrations(event_id,user_id) values(evt,resident);
  insert into public.kaisa_event_attendance(event_id,user_id,checked_in_at,checked_in_by)
    values(evt,resident,now()-interval '1 hour',ops);
  insert into public.kaisa_event_feedback(event_id,user_id,rating,feedback)
    values(evt,resident,5,'Existing feedback');
  select to_jsonb(e)-'status'-'cancellation_reason' into original from public.kaisa_events e where id=evt;
  perform public.kaisa_event_decision(evt,'hold','R05');
  assert (select status='on_hold' and to_jsonb(e)-'status'-'cancellation_reason'=original
    from public.kaisa_events e where id=evt);
  perform public.kaisa_event_decision(evt,'cancel','R05');
  assert (select status='cancelled' and to_jsonb(e)-'status'-'cancellation_reason'=original
    from public.kaisa_events e where id=evt);
  assert exists(select from public.kaisa_event_registrations where event_id=evt and user_id=resident);
  assert exists(select from public.kaisa_event_attendance where event_id=evt and user_id=resident);
  assert exists(select from public.kaisa_event_feedback where event_id=evt and user_id=resident);
  perform public.kaisa_event_decision(direct,'cancel','R08');
  assert (select status='cancelled' from public.kaisa_events where id=direct);
  begin
    perform public.kaisa_event_decision(past,'hold','R05');
    raise exception 'Completed event accepted hold';
  exception when raise_exception then
    if sqlerrm <> 'KAISA_INVALID_EVENT_TRANSITION' then raise; end if;
  end;
  begin
    perform public.kaisa_event_decision(direct,'hold','R05');
    raise exception 'Cancelled event accepted hold';
  exception when raise_exception then
    if sqlerrm <> 'KAISA_INVALID_EVENT_TRANSITION' then raise; end if;
  end;
  assert (select count(*)=2 from public.kaisa_events where legacy_venue_overlap);
  begin
    insert into public.kaisa_events(title,organization_name,location,starts_at,ends_at,
      capacity,status,registration_mode,legacy_venue_overlap)
    select 'New booking','Test organization',location,starts_at,ends_at,10,'published','none',true
    from public.kaisa_events where id=booked;
    raise exception 'Conflicting booking succeeded';
  exception when exclusion_violation then null;
  end;
  begin
    update public.kaisa_events set location='Shared venue',starts_at=now()+interval '5 days',
      ends_at=now()+interval '6 days',registration_mode='none' where id=direct;
    raise exception 'Conflicting reschedule succeeded';
  exception when exclusion_violation then null;
  end;
  perform public.kaisa_event_decision(booked,'hold','R05');
  begin
    perform public.kaisa_event_decision(booked,'release','R09');
    raise exception 'Conflicting release succeeded';
  exception when exclusion_violation then null;
  end;
  assert (select status='on_hold' from public.kaisa_events where id=booked);
end $$;
rollback;
