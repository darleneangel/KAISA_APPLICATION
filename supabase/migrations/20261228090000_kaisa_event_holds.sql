begin;
alter table public.kaisa_events drop constraint kaisa_events_status_check;
alter table public.kaisa_events add constraint kaisa_events_status_check
  check (status in ('draft','published','on_hold','cancelled'));

create table kaisa_monitoring_private.event_decisions (
  id bigint generated always as identity primary key,
  event_id uuid not null,
  actor_id uuid not null,
  action text not null,
  reason text,
  deadline date,
  corrective_action text,
  created_at timestamptz not null default clock_timestamp()
);
create index on kaisa_monitoring_private.event_decisions(event_id,id desc);
alter table kaisa_monitoring_private.event_decisions enable row level security;
revoke all on kaisa_monitoring_private.event_decisions from public, anon, authenticated;

create function kaisa_monitoring_private.event_warning(p_event uuid)
returns jsonb language sql stable set search_path='' as $$
  select jsonb_build_object(
    'reason', h.reason, 'deadline', h.deadline, 'corrective_action', h.corrective_action,
    'overdue', coalesce(h.deadline < (now() at time zone 'Asia/Manila')::date,false),
    'acknowledged', bool_or(d.action='acknowledge'),
    'requested', bool_or(d.action='request_review'))
  from kaisa_monitoring_private.event_decisions h
  join kaisa_monitoring_private.event_decisions d on d.event_id=h.event_id and d.id>=h.id
  where h.event_id=p_event and h.action='hold'
  group by h.id order by h.id desc limit 1
$$;
revoke all on function kaisa_monitoring_private.event_warning(uuid) from public,anon,authenticated;

-- Serialize scans and offline pass issuance with event decisions.
create function kaisa_monitoring_private.guard_event_attendance()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  perform 1 from public.kaisa_events
    where id=new.event_id and status='published' for update;
  if not found then raise exception 'KAISA_EVENT_UNAVAILABLE'; end if;
  return new;
end $$;
revoke all on function kaisa_monitoring_private.guard_event_attendance()
  from public,anon,authenticated;
create trigger kaisa_guard_event_attendance
  before insert or update on public.kaisa_event_attendance
  for each row execute function kaisa_monitoring_private.guard_event_attendance();
create trigger kaisa_guard_offline_pass
  before insert or update of token_hash,expires_at on public.kaisa_offline_event_passes
  for each row execute function kaisa_monitoring_private.guard_event_attendance();

create function public.kaisa_event_decision(
  p_event uuid, p_action text, p_code text default null, p_other text default null,
  p_deadline date default null, p_organization uuid default null
) returns void language plpgsql security definer set search_path='' as $$
declare
  e public.kaisa_events%rowtype;
  reason text;
  correction text;
  decision_id bigint;
  warning jsonb;
begin
  if p_action in ('acknowledge','request_review') then
    if public.kaisa_admin_is_allowed(p_organization) is not true or not exists (
      select from public.kaisa_event_checkin_sessions
      where event_id=p_event and organization_id=p_organization
    ) then raise exception 'KAISA_ORG_ADMIN_NOT_AUTHORIZED'; end if;
  else
    perform kaisa_monitoring_private.require_operations_moderation();
  end if;
  select * into strict e from public.kaisa_events where id=p_event for update;
  if e.status='on_hold' then
    warning := kaisa_monitoring_private.event_warning(p_event);
  end if;
  if p_action in ('acknowledge','request_review') then
    if e.status<>'on_hold' or warning is null
      or (p_action='acknowledge' and (warning->>'acknowledged')::boolean)
      or (p_action='request_review' and (warning->>'requested')::boolean)
    then raise exception 'KAISA_INVALID_EVENT_TRANSITION'; end if;
    perform kaisa_monitoring_private.write_org_audit(p_organization,auth.uid(),
      case when p_action='acknowledge' then 'Warning acknowledged' else 'Review requested' end,
      'Events',e.title);
  else
    if not coalesce((p_action='hold' and e.status='published' and e.ends_at>now())
      or (p_action='release' and e.status='on_hold' and e.ends_at>now())
      or (p_action='cancel' and e.status='on_hold'),false)
    then raise exception 'KAISA_INVALID_EVENT_TRANSITION'; end if;
    if p_action='hold' and (p_deadline is not null and p_deadline < (now() at time zone 'Asia/Manila')::date)
    then raise exception 'KAISA_INVALID_DEADLINE'; end if;
    if p_code='R10' then
      reason := nullif(btrim(p_other, E' \t\r\n'),'');
    elsif p_action='release' then
      reason := case p_code when 'R01' then 'Requirements complete'
        when 'R09' then 'Corrective action completed' end;
    else
      reason := case p_code when 'R02' then 'Incomplete requirements'
        when 'R03' then 'Invalid or inconsistent information'
        when 'R05' then 'Policy non-compliance'
        when 'R06' then 'Unable to verify submitted information'
        when 'R07' then 'Unauthorized activity'
        when 'R08' then 'Requested by authorized party' end;
    end if;
    if reason is null or length(reason)>500 then raise exception 'KAISA_INVALID_REASON'; end if;
    if p_action='hold' then
      correction := case p_code
        when 'R02' then 'Complete the missing requirements.'
        when 'R03' then 'Correct the inconsistent event information.'
        when 'R05' then 'Revise the event to comply with policy.'
        when 'R06' then 'Provide verifiable event information.'
        when 'R07' then 'Obtain authorization or remove the activity.'
        else 'Resolve the stated concern with Operations.' end;
    end if;
    -- Keep the original schedule intact. Publication triggers run on release only.
    update public.kaisa_events set
      status=case p_action when 'hold' then 'on_hold' when 'release' then 'published' else 'cancelled' end,
      cancellation_reason=case when p_action='cancel' then reason end
    where id=p_event;
    update public.kaisa_event_checkin_sessions
    set active=(p_action='release' and e.attendance_tracking)
    where event_id=p_event;
  end if;
  insert into kaisa_monitoring_private.event_decisions(event_id,actor_id,action,reason,deadline,corrective_action)
  values(p_event,auth.uid(),p_action,reason,case when p_action='hold' then p_deadline end,correction)
  returning id into decision_id;
  if p_action in ('hold','release','cancel') then
    insert into public.kaisa_notifications(recipient_id,kind,title,body,target_path,dedupe_key)
    select r.user_id,'event',case p_action when 'hold' then 'Event on hold'
      when 'release' then 'Event hold released' else 'Event cancelled' end,
      left(e.title,500),'/resident/my-events','event-decision:'||decision_id||':'||r.user_id
    from public.kaisa_event_registrations r
    where r.event_id=p_event and r.status='registered';
  end if;
end $$;

create function public.kaisa_operations_event_decisions()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  perform kaisa_monitoring_private.require_operations_moderation();
  return coalesce((select jsonb_agg(jsonb_build_object(
    'id',e.id,'title',e.title,'organization',e.organization_name,'status',e.status,
    'actionable',e.status='published' and e.ends_at>now(),
    'releasable', e.status='on_hold'
      and (e.starts_at at time zone 'Asia/Manila')::date > (now() at time zone 'Asia/Manila')::date
      and (e.registration_mode='none' or e.registration_closes_at>now()),
    'starts_at',e.starts_at,'location',e.location,
    'warning',case when e.status='on_hold' then kaisa_monitoring_private.event_warning(e.id) end,
    'history',h.entries
  ) order by e.status='on_hold' desc,e.starts_at)
  from public.kaisa_events e
  cross join lateral (
    select jsonb_agg(to_jsonb(d) order by d.id desc) entries
    from kaisa_monitoring_private.event_decisions d where d.event_id=e.id
  ) h
  where e.status='on_hold'
  ),'[]'::jsonb);
end $$;

create or replace function public.kaisa_admin_event_schedule(p_organization_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.kaisa_org_has_permission(p_organization_id, 'events.view') then
    raise exception 'KAISA_ORG_PERMISSION_REQUIRED';
  end if;

  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'event_id', e.id,
      'title', e.title,
      'category', e.category,
      'description', e.description,
      'objectives', e.objectives,
      'assembly_venue', e.assembly_venue,
      'location', e.location,
      'starts_at', e.starts_at,
      'ends_at', e.ends_at,
      'status', e.status,
      'warning', case when e.status='on_hold' then kaisa_monitoring_private.event_warning(e.id) end,
      'capacity', e.capacity,
      'registered', (
        select count(*) from public.kaisa_event_registrations r
        where r.event_id = e.id and r.status in ('registered', 'attended')
      ),
      'present', (
        select count(*) from public.kaisa_event_attendance a
        where a.event_id = e.id
      ),
      'completed', (
        select count(*) from public.kaisa_event_attendance a
        where a.event_id = e.id and a.checked_out_at is not null
      ),
      'audience', e.audience,
      'registration_mode', e.registration_mode,
      'registration_opens_at', e.registration_opens_at,
      'registration_closes_at', e.registration_closes_at,
      'registration_form', e.registration_form,
      'attendance_tracking', e.attendance_tracking,
      'cover_image_path', e.cover_image_path,
      'contact_name', e.contact_name,
      'contact_email', e.contact_email,
      'instructions', e.instructions,
      'cancellation_reason', e.cancellation_reason
    ) order by e.starts_at asc)
    from public.kaisa_events e
    where exists (
      select 1 from public.kaisa_event_checkin_sessions s
      where s.event_id = e.id and s.organization_id = p_organization_id
    )
  ), '[]'::jsonb);
end;
$$;

create or replace function public.kaisa_admin_save_event(
  p_organization_id uuid,
  p_event_id uuid,
  p_event jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_org_name text;
  v_existing_status text;
  v_title text;
  v_category text;
  v_description text;
  v_objectives text;
  v_assembly_venue text;
  v_location text;
  v_capacity integer;
  v_starts timestamptz;
  v_ends timestamptz;
  v_registration_opens timestamptz;
  v_registration_closes timestamptz;
  v_contact_name text;
  v_contact_email text;
  v_instructions text;
  v_audience text;
  v_registration_mode text;
  v_registration_form jsonb;
  v_attendance_tracking boolean;
  v_cover_image_path text;
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'KAISA_ORG_ADMIN_NOT_AUTHORIZED' using errcode = '42501';
  end if;
  if jsonb_typeof(p_event) is distinct from 'object' then
    raise exception 'KAISA_INVALID_EVENT_DATA';
  end if;

  select o.name into v_org_name
  from public.kaisa_organizations o
  where o.id = p_organization_id and o.status = 'published';
  if v_org_name is null then
    raise exception 'KAISA_ORGANIZATION_NOT_FOUND';
  end if;

  v_title := btrim(coalesce(p_event->>'title', ''));
  v_category := btrim(coalesce(nullif(p_event->>'category', ''), 'Community'));
  v_description := btrim(coalesce(p_event->>'description', ''));
  v_objectives := btrim(coalesce(p_event->>'objectives', ''));
  v_assembly_venue := btrim(coalesce(p_event->>'assembly_venue', ''));
  v_location := btrim(coalesce(p_event->>'location', ''));
  v_contact_name := nullif(btrim(coalesce(p_event->>'contact_name', '')), '');
  v_contact_email := nullif(btrim(coalesce(p_event->>'contact_email', '')), '');
  v_instructions := nullif(btrim(coalesce(p_event->>'instructions', '')), '');
  v_audience := coalesce(p_event->>'audience', 'Public');
  v_registration_mode := coalesce(p_event->>'registration_mode', 'instant');
  v_registration_form := coalesce(p_event->'registration_form', '[]'::jsonb);
  v_attendance_tracking := coalesce((p_event->>'attendance_tracking')::boolean, true);
  v_cover_image_path := nullif(btrim(coalesce(p_event->>'cover_image_path', '')), '');
  v_capacity := nullif(p_event->>'capacity', '')::integer;
  v_starts := nullif(p_event->>'starts_at', '')::timestamptz;
  v_ends := nullif(p_event->>'ends_at', '')::timestamptz;
  v_registration_opens := nullif(p_event->>'registration_opens_at', '')::timestamptz;
  v_registration_closes := nullif(p_event->>'registration_closes_at', '')::timestamptz;

  perform public.kaisa_validate_event_registration_form(v_registration_form);

  if char_length(v_title) not between 3 and 150
     or char_length(v_category) not between 1 and 60
     or char_length(v_location) not between 1 and 250
     or char_length(v_assembly_venue) > 250
     or char_length(v_description) > 5000
     or char_length(v_objectives) > 2000
     or v_capacity is null or v_capacity not between 1 and 100000
     or v_starts is null or v_ends is null or v_ends <= v_starts
     or v_audience not in ('Public', 'Members only')
     or v_registration_mode not in ('none', 'instant')
     or char_length(coalesce(v_contact_name, '')) > 120
     or char_length(coalesce(v_contact_email, '')) > 254
     or char_length(coalesce(v_instructions, '')) > 4000 then
    raise exception 'KAISA_INVALID_EVENT_DATA';
  end if;

  if v_contact_email is not null
     and v_contact_email !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$' then
    raise exception 'KAISA_INVALID_CONTACT_EMAIL';
  end if;

  if v_registration_mode = 'instant' then
    if v_registration_opens is null then
      v_registration_opens := now();
    end if;
    if v_registration_closes is null then
      v_registration_closes := v_starts;
    end if;
    if v_registration_opens >= v_registration_closes
       or v_registration_closes > v_starts then
      raise exception 'KAISA_INVALID_REGISTRATION_WINDOW';
    end if;
  else
    v_registration_opens := null;
    v_registration_closes := null;
    if jsonb_array_length(v_registration_form) > 0 then
      raise exception 'KAISA_REGISTRATION_FORM_REQUIRES_REGISTRATION';
    end if;
  end if;

  if v_cover_image_path is not null
     and (left(v_cover_image_path, char_length(p_organization_id::text) + 1)
          <> p_organization_id::text || '/'
       or v_cover_image_path !~ (
          '^' || p_organization_id::text || '/[A-Za-z0-9_-]+\.(jpg|jpeg|png|webp)$'
       )) then
    raise exception 'KAISA_INVALID_EVENT_IMAGE_PATH';
  end if;

  if p_event_id is null then
    insert into public.kaisa_events(
      title, organization_name, category, description, objectives,
      assembly_venue, location, starts_at, ends_at, capacity, status,
      contact_name, contact_email, instructions, audience, registration_mode,
      registration_opens_at, registration_closes_at, registration_form,
      attendance_tracking, cover_image_path
    ) values (
      v_title, v_org_name, v_category, v_description, v_objectives,
      v_assembly_venue, v_location, v_starts, v_ends, v_capacity, 'draft',
      v_contact_name, v_contact_email, v_instructions, v_audience,
      v_registration_mode, v_registration_opens, v_registration_closes,
      v_registration_form, v_attendance_tracking, v_cover_image_path
    ) returning id into v_id;

    insert into public.kaisa_event_checkin_sessions(
      event_id, organization_id, opens_at, closes_at, active
    ) values (v_id, p_organization_id, v_starts, v_ends, false);
  else
    select e.status into v_existing_status
    from public.kaisa_events e
    join public.kaisa_event_checkin_sessions s on s.event_id = e.id
    where e.id = p_event_id and s.organization_id = p_organization_id
    for update of e, s;
    if not found then
      raise exception 'KAISA_EVENT_NOT_ASSIGNED_TO_ORGANIZATION' using errcode = '42501';
    end if;
    if v_existing_status not in ('draft','on_hold') then
      raise exception 'KAISA_EVENT_NOT_EDITABLE';
    end if;

    if v_existing_status='on_hold' and exists (
      select from public.kaisa_event_registrations where event_id=p_event_id
        and status in ('registered','attended')
      having count(*) > v_capacity or v_registration_mode='none'
    ) then raise exception 'KAISA_EXISTING_REGISTRATIONS'; end if;

    update public.kaisa_events set
      title = v_title,
      organization_name = v_org_name,
      category = v_category,
      description = v_description,
      objectives = v_objectives,
      assembly_venue = v_assembly_venue,
      location = v_location,
      starts_at = v_starts,
      ends_at = v_ends,
      capacity = v_capacity,
      contact_name = v_contact_name,
      contact_email = v_contact_email,
      instructions = v_instructions,
      audience = v_audience,
      registration_mode = v_registration_mode,
      registration_opens_at = v_registration_opens,
      registration_closes_at = v_registration_closes,
      registration_form = v_registration_form,
      attendance_tracking = v_attendance_tracking,
      cover_image_path = v_cover_image_path
    where id = p_event_id;

    update public.kaisa_event_checkin_sessions set
      opens_at = v_starts,
      closes_at = v_ends,
      active = false
    where event_id = p_event_id and organization_id = p_organization_id;
    v_id := p_event_id;
  end if;

  return v_id;
end;
$$;

create or replace function public.kaisa_admin_save_event_v2(
  p_organization_id uuid,
  p_event_id uuid,
  p_event jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_contact_phone text;
  v_bayanihan_hours numeric;
begin
  if jsonb_typeof(p_event) is distinct from 'object' then
    raise exception 'KAISA_INVALID_EVENT_DATA';
  end if;

  v_contact_phone := nullif(btrim(coalesce(p_event->>'contact_phone', '')), '');
  if v_contact_phone is not null
     and v_contact_phone !~ '^09[0-9]{9}$' then
    raise exception 'KAISA_INVALID_CONTACT_PHONE';
  end if;

  v_bayanihan_hours := nullif(p_event->>'bayanihan_hours', '')::numeric;
  if v_bayanihan_hours is null
     or v_bayanihan_hours < 0
     or v_bayanihan_hours > 24
     or v_bayanihan_hours * 2 <> trunc(v_bayanihan_hours * 2) then
    raise exception 'KAISA_INVALID_BAYANIHAN_HOURS';
  end if;

  v_id := public.kaisa_admin_save_event(
    p_organization_id,
    p_event_id,
    p_event
  );

  update public.kaisa_events e
  set contact_phone = v_contact_phone,
      bayanihan_hours = v_bayanihan_hours
  from public.kaisa_event_checkin_sessions s
  where e.id = v_id
    and s.event_id = e.id
    and s.organization_id = p_organization_id
    and e.status in ('draft','on_hold');

  if not found then
    raise exception 'KAISA_EVENT_NOT_ASSIGNED_TO_ORGANIZATION';
  end if;

  return v_id;
end;
$$;

create or replace function public.kaisa_my_events()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', e.id, 'event_status', e.status,
    'title', e.title,
    'organization_name', e.organization_name,
    'category', e.category,
    'description', e.description,
    'objectives', e.objectives,
    'assembly_venue', e.assembly_venue,
    'location', e.location,
    'starts_at', e.starts_at,
    'ends_at', e.ends_at,
    'capacity', e.capacity,
    'audience', e.audience,
    'registration_mode', e.registration_mode,
    'registration_opens_at', e.registration_opens_at,
    'registration_closes_at', e.registration_closes_at,
    'registration_form', e.registration_form,
    'cover_image_path', e.cover_image_path,
    'registered_count', (
      select count(*) from public.kaisa_event_registrations r
      where r.event_id = e.id and r.status in ('registered', 'attended')
    ),
    'my_status', (
      select r.status from public.kaisa_event_registrations r
      where r.event_id = e.id and r.user_id = (select auth.uid())
    )
  ) order by e.starts_at), '[]'::jsonb)
  from public.kaisa_events e
  where e.status in ('published','on_hold','cancelled')
    and exists (select from public.kaisa_event_registrations r
      where r.event_id=e.id and r.user_id=auth.uid());
$$;
revoke all on function public.kaisa_event_decision(uuid,text,text,text,date,uuid),
  public.kaisa_operations_event_decisions(), public.kaisa_my_events() from public,anon,authenticated;
grant execute on function public.kaisa_event_decision(uuid,text,text,text,date,uuid),
  public.kaisa_operations_event_decisions(), public.kaisa_my_events() to authenticated;
create or replace function kaisa_monitoring_private.operations_audit_feed()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  result jsonb;
begin
  perform kaisa_monitoring_private.require_operations_moderation();

  with audit_rows as (
    select h.id::text, h.created_at, h.performed_by,
      'Official Announcements'::text as module,
      h.action::text as action,
      coalesce(h.new_data->>'title', a.title) as subject,
      h.announcement_id::text as reference,
      h.reason as description,
      jsonb_strip_nulls(jsonb_build_object(
        'title', h.previous_data->'title',
        'category', h.previous_data->'category',
        'priority', h.previous_data->'priority',
        'status', h.previous_status,
        'version', h.previous_data->'version'
      )) as previous_values,
      jsonb_strip_nulls(jsonb_build_object(
        'title', h.new_data->'title',
        'category', h.new_data->'category',
        'priority', h.new_data->'priority',
        'status', h.new_status,
        'version', h.new_data->'version'
      )) as updated_values
    from kaisa_monitoring_private.lgu_announcement_history h
    join kaisa_monitoring_private.lgu_announcements a on a.id = h.announcement_id

    union all

    select h.id::text, h.created_at, h.performed_by, 'Event Management',
      case h.new_status
        when 'investigating' then 'Review started'
        when 'resolved' then 'Report resolved'
        when 'dismissed' then 'Report dismissed'
        else 'Review status changed'
      end,
      e.title, h.report_id::text, h.reason,
      jsonb_build_object('status', h.previous_status),
      jsonb_build_object('status', h.new_status)
    from kaisa_monitoring_private.event_moderation_history h
    join public.kaisa_event_private_reports r on r.id = h.report_id
    left join public.kaisa_events e on e.id = r.event_id

    union all

    select 'event-decision-'||d.id, d.created_at, d.actor_id, 'Event Management',
      case d.action when 'hold' then 'Placed on hold' when 'release' then 'Hold released'
        when 'acknowledge' then 'Warning acknowledged'
        when 'request_review' then 'Review requested' else 'Cancelled' end,
      e.title, d.event_id::text, d.reason, null::jsonb,
      jsonb_build_object('deadline',d.deadline,'corrective_action',d.corrective_action)
    from kaisa_monitoring_private.event_decisions d
    left join public.kaisa_events e on e.id=d.event_id

    union all

    -- Auth audit persistence is configured separately. Only expose persisted
    -- login/logout records for accounts currently assigned to Operations.
    -- Never return the Auth payload, metadata, session data, or IP address.
    select h.id::text, h.created_at, u.id, 'Authentication',
      case h.payload->>'action' when 'login' then 'Login' else 'Logout' end,
      'Operations administrator account', null::text, null::text,
      null::jsonb, null::jsonb
    from auth.audit_log_entries h
    join auth.users u on u.id::text = h.payload->>'actor_id'
    where h.payload->>'action' in ('login', 'logout')
      and u.raw_app_meta_data->>'kaisa_lgu_role' = 'lgu_operations_admin'
      and u.raw_app_meta_data->'is_super_admin' = 'true'::jsonb
      and u.deleted_at is null
  ), projected as (
    select a.*, nullif(btrim(u.raw_user_meta_data->>'full_name'), '') as administrator_name,
      nullif(btrim(u.email), '') as administrator_email
    from audit_rows a
    left join auth.users u on u.id = a.performed_by
  )
  select coalesce(jsonb_agg(
    to_jsonb(p) - 'performed_by' order by p.created_at desc, p.id desc
  ), '[]'::jsonb)
  into result
  from projected p;

  return result;
end;
$$;

notify pgrst, 'reload schema';
commit;
