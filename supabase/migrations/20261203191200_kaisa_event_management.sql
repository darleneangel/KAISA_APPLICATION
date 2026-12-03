alter table public.kaisa_events
  add column if not exists objectives text not null default '',
  add column if not exists assembly_venue text not null default '',
  add column if not exists audience text not null default 'Public',
  add column if not exists registration_mode text not null default 'instant',
  add column if not exists registration_opens_at timestamptz,
  add column if not exists registration_closes_at timestamptz,
  add column if not exists registration_form jsonb not null default '[]'::jsonb,
  add column if not exists attendance_tracking boolean not null default true,
  add column if not exists cover_image_path text,
  add column if not exists cancellation_reason text;

alter table public.kaisa_event_registrations
  add column if not exists form_responses jsonb not null default '{}'::jsonb;

alter table public.kaisa_events
  add constraint kaisa_events_audience_valid
    check (audience in ('Public', 'Members only')),
  add constraint kaisa_events_registration_mode_valid
    check (registration_mode in ('none', 'instant')),
  add constraint kaisa_events_registration_form_array
    check (jsonb_typeof(registration_form) = 'array');

alter table public.kaisa_event_registrations
  add constraint kaisa_event_registration_answers_object
    check (jsonb_typeof(form_responses) = 'object');

create or replace function public.kaisa_validate_event_registration_form(p_form jsonb)
returns void
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_field jsonb;
  v_count integer;
begin
  if jsonb_typeof(p_form) is distinct from 'array' then
    raise exception 'KAISA_INVALID_REGISTRATION_FORM';
  end if;
  v_count := jsonb_array_length(p_form);
  if v_count > 12 then
    raise exception 'KAISA_TOO_MANY_REGISTRATION_FIELDS';
  end if;

  for v_field in select value from jsonb_array_elements(p_form)
  loop
    if jsonb_typeof(v_field) is distinct from 'object'
       or coalesce(v_field->>'id', '') !~ '^[a-z][a-z0-9_-]{0,63}$'
       or char_length(btrim(coalesce(v_field->>'label', ''))) not between 1 and 120
       or coalesce(v_field->>'type', '') not in ('short_text', 'long_text', 'yes_no')
       or jsonb_typeof(v_field->'required') is distinct from 'boolean' then
      raise exception 'KAISA_INVALID_REGISTRATION_FIELD';
    end if;
  end loop;

  if (
    select count(distinct value->>'id')
    from jsonb_array_elements(p_form)
  ) <> v_count then
    raise exception 'KAISA_DUPLICATE_REGISTRATION_FIELD';
  end if;
end;
$$;
revoke all on function public.kaisa_validate_event_registration_form(jsonb)
  from public, anon, authenticated;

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
revoke all on function public.kaisa_admin_event_schedule(uuid) from public, anon;
grant execute on function public.kaisa_admin_event_schedule(uuid) to authenticated;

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
    if v_existing_status <> 'draft' then
      raise exception 'KAISA_ONLY_DRAFT_EVENTS_ARE_EDITABLE';
    end if;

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
revoke all on function public.kaisa_admin_save_event(uuid, uuid, jsonb) from public, anon;
grant execute on function public.kaisa_admin_save_event(uuid, uuid, jsonb) to authenticated;

create or replace function public.kaisa_admin_publish_event(
  p_organization_id uuid,
  p_event_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_event public.kaisa_events%rowtype;
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'KAISA_ORG_ADMIN_NOT_AUTHORIZED' using errcode = '42501';
  end if;

  select e.* into v_event
  from public.kaisa_events e
  join public.kaisa_event_checkin_sessions s on s.event_id = e.id
  where e.id = p_event_id and s.organization_id = p_organization_id
  for update of e, s;
  if not found then
    raise exception 'KAISA_EVENT_NOT_ASSIGNED_TO_ORGANIZATION' using errcode = '42501';
  end if;
  if v_event.status <> 'draft' then
    raise exception 'KAISA_ONLY_DRAFT_EVENTS_CAN_BE_PUBLISHED';
  end if;
  if v_event.starts_at <= now() then
    raise exception 'KAISA_EVENT_ALREADY_STARTED';
  end if;

  update public.kaisa_events set status = 'published' where id = p_event_id;
  update public.kaisa_event_checkin_sessions set active = v_event.attendance_tracking
  where event_id = p_event_id and organization_id = p_organization_id;
end;
$$;
revoke all on function public.kaisa_admin_publish_event(uuid, uuid) from public, anon;
grant execute on function public.kaisa_admin_publish_event(uuid, uuid) to authenticated;

create or replace function public.kaisa_admin_cancel_event(
  p_organization_id uuid,
  p_event_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_event public.kaisa_events%rowtype;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'KAISA_ORG_ADMIN_NOT_AUTHORIZED' using errcode = '42501';
  end if;
  if char_length(coalesce(v_reason, '')) > 1000 then
    raise exception 'KAISA_INVALID_CANCELLATION_REASON';
  end if;

  select e.* into v_event
  from public.kaisa_events e
  join public.kaisa_event_checkin_sessions s on s.event_id = e.id
  where e.id = p_event_id and s.organization_id = p_organization_id
  for update of e, s;
  if not found then
    raise exception 'KAISA_EVENT_NOT_ASSIGNED_TO_ORGANIZATION' using errcode = '42501';
  end if;
  if v_event.status not in ('draft', 'published') then
    raise exception 'KAISA_EVENT_ALREADY_CANCELLED';
  end if;
  if v_event.starts_at <= now() or exists (
    select 1 from public.kaisa_event_attendance a where a.event_id = p_event_id
  ) then
    raise exception 'KAISA_CANNOT_CANCEL_STARTED_EVENT';
  end if;

  update public.kaisa_events set
    status = 'cancelled',
    cancellation_reason = coalesce(v_reason, 'Cancelled by organization administrator.')
  where id = p_event_id;
  update public.kaisa_event_checkin_sessions set active = false
  where event_id = p_event_id and organization_id = p_organization_id;
end;
$$;
revoke all on function public.kaisa_admin_cancel_event(uuid, uuid, text) from public, anon;
grant execute on function public.kaisa_admin_cancel_event(uuid, uuid, text) to authenticated;

create or replace function public.kaisa_admin_cancel_event(
  p_organization_id uuid,
  p_event_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.kaisa_admin_cancel_event(p_organization_id, p_event_id, null);
end;
$$;
revoke all on function public.kaisa_admin_cancel_event(uuid, uuid) from public, anon;
grant execute on function public.kaisa_admin_cancel_event(uuid, uuid) to authenticated;

create or replace function public.kaisa_admin_event_registrations(
  p_organization_id uuid,
  p_event_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'KAISA_ORG_ADMIN_NOT_AUTHORIZED' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.kaisa_event_checkin_sessions s
    where s.organization_id = p_organization_id and s.event_id = p_event_id
  ) then
    raise exception 'KAISA_EVENT_NOT_ASSIGNED_TO_ORGANIZATION' using errcode = '42501';
  end if;

  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'registration_id', r.id,
      'name', coalesce(nullif(btrim(concat_ws(' ', p.first_name, p.last_name)), ''), 'KAISA resident'),
      'status', r.status,
      'registered_at', r.registered_at,
      'answers', r.form_responses
    ) order by r.registered_at asc)
    from public.kaisa_event_registrations r
    left join public.resident_profiles p on p.user_id = r.user_id
    where r.event_id = p_event_id and r.status in ('registered', 'attended')
  ), '[]'::jsonb);
end;
$$;
revoke all on function public.kaisa_admin_event_registrations(uuid, uuid) from public, anon;
grant execute on function public.kaisa_admin_event_registrations(uuid, uuid) to authenticated;

create or replace function public.kaisa_events_catalog()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', e.id,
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
  where e.status = 'published';
$$;
revoke all on function public.kaisa_events_catalog() from public, anon;
grant execute on function public.kaisa_events_catalog() to authenticated;

create or replace function public.kaisa_register_event(
  p_event_id uuid,
  p_answers jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_event public.kaisa_events%rowtype;
  v_organization_id uuid;
  v_count integer;
  v_current text;
  v_answers jsonb := coalesce(p_answers, '{}'::jsonb);
  v_field jsonb;
  v_value jsonb;
  v_answer text;
  v_key text;
  v_max_length integer;
begin
  if v_user is null then
    raise exception 'KAISA_LOGIN_REQUIRED';
  end if;
  if not public.kaisa_is_tier2(v_user) then
    raise exception 'KAISA_TIER2_REQUIRED';
  end if;
  if jsonb_typeof(v_answers) is distinct from 'object' then
    raise exception 'KAISA_INVALID_REGISTRATION_ANSWERS';
  end if;

  select * into v_event
  from public.kaisa_events
  where id = p_event_id
  for update;
  if not found or v_event.status <> 'published' then
    raise exception 'KAISA_EVENT_UNAVAILABLE';
  end if;
  if v_event.registration_mode = 'none' then
    raise exception 'KAISA_REGISTRATION_NOT_REQUIRED';
  end if;
  if v_event.starts_at <= now()
     or (v_event.registration_opens_at is not null and v_event.registration_opens_at > now())
     or (v_event.registration_closes_at is not null and v_event.registration_closes_at <= now()) then
    raise exception 'KAISA_REGISTRATION_CLOSED';
  end if;

  if v_event.instructions ~* '(?n)^Registration requirements:[[:blank:]]*[^[:space:]]' then
    raise exception 'KAISA_ORGANIZER_APPROVAL_REQUIRED';
  end if;

  select s.organization_id into v_organization_id
  from public.kaisa_event_checkin_sessions s
  where s.event_id = p_event_id;
  if v_event.audience = 'Members only' and not exists (
    select 1 from public.kaisa_organization_memberships m
    where m.organization_id = v_organization_id
      and m.user_id = v_user
      and m.status = 'approved'
  ) then
    raise exception 'KAISA_ORGANIZATION_MEMBERSHIP_REQUIRED';
  end if;

  for v_key in select jsonb_object_keys(v_answers)
  loop
    if not exists (
      select 1 from jsonb_array_elements(v_event.registration_form) f
      where f->>'id' = v_key
    ) then
      raise exception 'KAISA_UNKNOWN_REGISTRATION_ANSWER';
    end if;
  end loop;

  for v_field in select value from jsonb_array_elements(v_event.registration_form)
  loop
    v_value := v_answers->(v_field->>'id');
    if v_value is null then
      if (v_field->>'required')::boolean then
        raise exception 'KAISA_REQUIRED_REGISTRATION_ANSWER_MISSING';
      end if;
      continue;
    end if;
    if jsonb_typeof(v_value) is distinct from 'string' then
      raise exception 'KAISA_INVALID_REGISTRATION_ANSWER';
    end if;

    v_answer := btrim(v_value #>> '{}');
    if v_answer = '' and (v_field->>'required')::boolean then
      raise exception 'KAISA_REQUIRED_REGISTRATION_ANSWER_MISSING';
    end if;
    if v_answer = '' then
      continue;
    end if;

    if v_field->>'type' = 'yes_no' then
      if v_answer not in ('Yes', 'No') then
        raise exception 'KAISA_INVALID_REGISTRATION_ANSWER';
      end if;
    else
      v_max_length := case when v_field->>'type' = 'short_text' then 250 else 2000 end;
      if char_length(v_answer) > v_max_length then
        raise exception 'KAISA_REGISTRATION_ANSWER_TOO_LONG';
      end if;
    end if;
  end loop;

  select status into v_current
  from public.kaisa_event_registrations
  where event_id = p_event_id and user_id = v_user;
  if v_current in ('registered', 'attended') then
    raise exception 'KAISA_ALREADY_REGISTERED';
  end if;

  select count(*) into v_count
  from public.kaisa_event_registrations
  where event_id = p_event_id and status in ('registered', 'attended');
  if v_count >= v_event.capacity then
    raise exception 'KAISA_EVENT_FULL';
  end if;

  insert into public.kaisa_event_registrations(
    event_id, user_id, status, registered_at, cancelled_at, form_responses
  ) values (p_event_id, v_user, 'registered', now(), null, v_answers)
  on conflict (event_id, user_id) do update
  set status = 'registered',
      registered_at = now(),
      cancelled_at = null,
      form_responses = excluded.form_responses;
end;
$$;

create or replace function public.kaisa_register_event(p_event_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.kaisa_register_event(p_event_id, '{}'::jsonb);
end;
$$;
revoke all on function public.kaisa_register_event(uuid, jsonb) from public, anon;
revoke all on function public.kaisa_register_event(uuid) from public, anon;
grant execute on function public.kaisa_register_event(uuid, jsonb) to authenticated;
grant execute on function public.kaisa_register_event(uuid) to authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'kaisa-event-covers',
  'kaisa-event-covers',
  true,
  5242880,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists kaisa_event_covers_admin_upload on storage.objects;
create policy kaisa_event_covers_admin_upload
on storage.objects for insert to authenticated
with check (
  bucket_id = 'kaisa-event-covers'
  and public.kaisa_admin_is_allowed(((storage.foldername(name))[1])::uuid)
);

drop policy if exists kaisa_event_covers_admin_update on storage.objects;
create policy kaisa_event_covers_admin_update
on storage.objects for update to authenticated
using (
  bucket_id = 'kaisa-event-covers'
  and public.kaisa_admin_is_allowed(((storage.foldername(name))[1])::uuid)
)
with check (
  bucket_id = 'kaisa-event-covers'
  and public.kaisa_admin_is_allowed(((storage.foldername(name))[1])::uuid)
);

drop policy if exists kaisa_event_covers_admin_delete on storage.objects;
create policy kaisa_event_covers_admin_delete
on storage.objects for delete to authenticated
using (
  bucket_id = 'kaisa-event-covers'
  and public.kaisa_admin_is_allowed(((storage.foldername(name))[1])::uuid)
);
