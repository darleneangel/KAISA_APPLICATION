-- Run with psql -v ON_ERROR_STOP=1 on a local database with migrations applied.
begin;
do $$
declare
  ops uuid := gen_random_uuid();
  admin uuid := gen_random_uuid();
  resident uuid := gen_random_uuid();
  other_resident uuid := gen_random_uuid();
  org uuid := gen_random_uuid();
  evt uuid := gen_random_uuid();
  day_due date := (now() at time zone 'Asia/Manila')::date + 2;
  info jsonb;
  original_schedule jsonb;
  competing uuid := gen_random_uuid();
begin
  insert into auth.users(id) values (admin),(resident),(other_resident);
  insert into auth.users(id,raw_app_meta_data)
    values (ops,'{"is_super_admin":true,"kaisa_lgu_role":"lgu_operations_admin"}');
  insert into public.kaisa_entitlements(user_id,tier) values(other_resident,2)
    on conflict(user_id) do update set tier=2;
  insert into public.kaisa_organizations(id,name,status) values(org,org::text,'published');
  insert into public.kaisa_organization_memberships(organization_id,user_id,role,status)
    values(org,admin,'Admin','approved');
  insert into public.kaisa_events(id,title,organization_name,location,starts_at,ends_at,
    capacity,status,registration_opens_at,registration_closes_at)
    values(evt,'Hold test',org::text,evt::text,now()+interval '5 days',
      now()+interval '6 days',10,'published',now(),now()+interval '4 days');
  insert into public.kaisa_event_checkin_sessions(event_id,organization_id,opens_at,closes_at,active)
    values(evt,org,now()+interval '5 days',now()+interval '6 days',false);
  insert into public.kaisa_event_registrations(event_id,user_id) values(evt,resident);
  perform set_config('request.jwt.claim.sub',ops::text,true);
  begin
    perform public.kaisa_event_decision(evt,'cancel','R05');
    raise exception 'Published event cancelled without a hold';
  exception when raise_exception then
    if sqlerrm <> 'KAISA_INVALID_EVENT_TRANSITION' then raise; end if;
  end;
  assert (select status='published' from public.kaisa_events where id=evt);
  begin
    perform public.kaisa_event_decision(evt,'hold','R10',' ',day_due);
    raise exception 'Blank reason accepted';
  exception when raise_exception then
    if sqlerrm <> 'KAISA_INVALID_REASON' then raise; end if;
  end;
  select jsonb_build_array(starts_at,ends_at,registration_opens_at,registration_closes_at,location)
    into original_schedule from public.kaisa_events where id=evt;
  perform public.kaisa_event_decision(evt,'hold','R02');
  assert (select original_schedule=jsonb_build_array(starts_at,ends_at,registration_opens_at,
    registration_closes_at,location) from public.kaisa_events where id=evt);
  assert (kaisa_monitoring_private.event_warning(evt)->>'overdue')::boolean is false;
  assert kaisa_monitoring_private.event_warning(evt)->>'deadline' is null;
  assert not exists(select from jsonb_array_elements(public.kaisa_events_catalog()) x
    where x->>'id'=evt::text);
  assert exists(select from public.kaisa_notifications where recipient_id=resident
    and title='Event on hold');
  perform set_config('request.jwt.claim.sub',other_resident::text,true);
  assert not exists(select from jsonb_array_elements(public.kaisa_my_events()) x
    where x->>'id'=evt::text);
  begin
    perform public.kaisa_register_event(evt);
    raise exception 'Registration unexpectedly succeeded';
  exception when raise_exception then
    if sqlerrm <> 'KAISA_EVENT_UNAVAILABLE' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub',resident::text,true);
  assert exists(select from jsonb_array_elements(public.kaisa_my_events()) x
    where x->>'id'=evt::text and x->>'event_status'='on_hold' and x->>'my_status'='registered');
  perform set_config('request.jwt.claim.sub',admin::text,true);
  begin
    perform public.kaisa_admin_publish_event(org,evt);
    raise exception 'Published while held';
  exception when raise_exception then
    if sqlerrm <> 'KAISA_ONLY_DRAFT_EVENTS_CAN_BE_PUBLISHED' then raise; end if;
  end;
  perform public.kaisa_event_decision(evt,'acknowledge',p_organization=>org);
  assert (select status='on_hold' from public.kaisa_events where id=evt);
  assert (kaisa_monitoring_private.event_warning(evt)->>'acknowledged')::boolean;
  assert not public.kaisa_can_scan_event(evt);
  begin
    insert into public.kaisa_event_attendance(event_id,user_id,checked_in_at,checked_in_by)
      values(evt,resident,now(),admin);
    raise exception 'Attendance unexpectedly succeeded';
  exception when raise_exception then
    if sqlerrm <> 'KAISA_EVENT_UNAVAILABLE' then raise; end if;
  end;
  perform public.kaisa_event_decision(evt,'request_review',p_organization=>org);
  begin
    perform public.kaisa_event_decision(evt,'release','R09');
    raise exception 'Release unexpectedly succeeded';
  exception when others then
    if sqlerrm='Release unexpectedly succeeded' then raise; end if;
  end;
  select to_jsonb(e) into info from public.kaisa_events e where id=evt;
  perform public.kaisa_admin_save_event_v2(org,evt,info||'{"title":"Corrected title","status":"published","bayanihan_hours":0}');
  assert (select status='on_hold' from public.kaisa_events where id=evt);
  perform set_config('request.jwt.claim.sub',ops::text,true);
  -- A new booking can occupy a held slot. Release must recheck the venue.
  insert into public.kaisa_events(id,title,organization_name,location,starts_at,ends_at,
    capacity,status,registration_opens_at,registration_closes_at)
    values(competing,'Competing event',org::text,evt::text,now()+interval '5 days',
      now()+interval '6 days',10,'published',now(),now()+interval '4 days');
  begin
    perform public.kaisa_event_decision(evt,'release','R09');
    raise exception 'Conflicting release succeeded';
  exception when exclusion_violation then null;
  end;
  assert (select status='on_hold' from public.kaisa_events where id=evt);
  update public.kaisa_events set location=competing::text where id=competing;
  perform public.kaisa_event_decision(evt,'release','R09');
  assert exists(select from jsonb_array_elements(public.kaisa_events_catalog()) x
    where x->>'id'=evt::text);
  perform public.kaisa_event_decision(evt,'hold','R10','Safety review',day_due);
  update kaisa_monitoring_private.event_decisions set deadline=day_due-3
    where event_id=evt and reason='Safety review';
  info := kaisa_monitoring_private.event_warning(evt);
  assert (info->>'overdue')::boolean and not (info->>'requested')::boolean;
  assert (select status='on_hold' from public.kaisa_events where id=evt);
  perform public.kaisa_event_decision(evt,'cancel','R05');
  assert (select status='cancelled' from public.kaisa_events where id=evt);
  assert (select original_schedule=jsonb_build_array(starts_at,ends_at,registration_opens_at,
    registration_closes_at,location) from public.kaisa_events where id=evt);
  assert not exists(select from jsonb_array_elements(public.kaisa_events_catalog()) x
    where x->>'id'=evt::text);
  perform set_config('request.jwt.claim.sub',resident::text,true);
  assert exists(select from jsonb_array_elements(public.kaisa_my_events()) x
    where x->>'id'=evt::text and x->>'event_status'='cancelled');
  perform set_config('request.jwt.claim.sub',ops::text,true);
  begin
    perform public.kaisa_event_decision(evt,'release','R09');
    raise exception 'Cancelled event was released';
  exception when raise_exception then
    if sqlerrm <> 'KAISA_INVALID_EVENT_TRANSITION' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub',other_resident::text,true);
  begin
    perform public.kaisa_register_event(evt);
    raise exception 'Cancelled event accepted registration';
  exception when raise_exception then
    if sqlerrm <> 'KAISA_EVENT_UNAVAILABLE' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub',ops::text,true);
  assert (select count(*)=6 from kaisa_monitoring_private.event_decisions where event_id=evt);
  assert (select status='registered' from public.kaisa_event_registrations where event_id=evt);
  assert exists(select from jsonb_array_elements(public.kaisa_operations_audit_feed()) x
    where x->>'reference'=evt::text and x->>'action'='Cancelled');
end $$;
rollback;
