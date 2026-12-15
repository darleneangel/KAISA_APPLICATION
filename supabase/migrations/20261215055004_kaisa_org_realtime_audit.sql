begin;

create table public.kaisa_org_audit_events (
  id bigint generated always as identity primary key,
  organization_id uuid not null references public.kaisa_organizations(id) on delete cascade,
  created_at timestamptz not null default now(),
  actor_name text not null,
  actor_role text,
  actor_permissions text[] not null default '{}',
  action text not null,
  module text not null,
  subject text not null,
  browser text,
  device text
);

create index kaisa_org_audit_events_scope_created
  on public.kaisa_org_audit_events (organization_id, created_at desc, id desc);

alter table public.kaisa_org_audit_events enable row level security;
revoke all on public.kaisa_org_audit_events from public, anon, authenticated;
grant select on public.kaisa_org_audit_events to authenticated;

create policy kaisa_org_audit_admin_read on public.kaisa_org_audit_events
for select to authenticated
using (
  public.kaisa_admin_is_allowed(organization_id)
);

-- Deliberately keep only display labels and coarse device categories. Source
-- payloads can include contact details, attendance identifiers, and private notes.
create function kaisa_monitoring_private.write_org_audit(
  p_org uuid, p_actor uuid, p_action text, p_module text, p_subject text
) returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor_name text;
  v_actor_role text;
  v_actor_permissions text[] := array[]::text[];
  v_user_agent text;
  v_browser text;
  v_device text;
begin
  if p_org is null then return; end if;
  select nullif(pg_catalog.btrim(r.full_name), '')
    into v_actor_name from public.resident_profiles r where r.user_id = p_actor;
  select m.role into v_actor_role from public.kaisa_organization_memberships m
    where m.organization_id = p_org and m.user_id = p_actor and m.status = 'approved'
    limit 1;
  if v_actor_role = 'Admin' then
    v_actor_permissions := array[
      'events.view',
      'attendance.scan',
      'reports.view',
      'reports.export',
      'organization.edit_profile'
    ]::text[];
  elsif v_actor_role = 'Officer' then
    select coalesce(pg_catalog.array_agg(g.permission_key order by g.permission_key), array[]::text[])
      into v_actor_permissions
      from public.kaisa_org_staff_permission_grants g
      where g.organization_id = p_org and g.user_id = p_actor;
  end if;
  if v_actor_role is null and exists (
    select 1 from auth.users u where u.id = p_actor
      and u.raw_app_meta_data->>'kaisa_lgu_role' = 'lgu_verification_admin'
      and u.raw_app_meta_data->>'is_super_admin' = 'true'
  ) then
    v_actor_role := 'Community Affairs';
  end if;
  if p_actor is not null and p_actor = (select auth.uid()) then
    v_user_agent := pg_catalog.lower(coalesce(
      nullif(pg_catalog.current_setting('request.headers', true), '')::jsonb->>'user-agent', ''
    ));
    v_browser := case
      when v_user_agent ~ 'edg(a|ios)?/' then 'Edge'
      when v_user_agent ~ '(opr|opera)/' then 'Opera'
      when v_user_agent ~ '(chrome|crios)/' then 'Chrome'
      when v_user_agent ~ '(firefox|fxios)/' then 'Firefox'
      when v_user_agent ~ 'safari/' then 'Safari'
    end;
    v_device := case
      when v_user_agent ~ 'ipad|tablet' then 'Tablet'
      when v_user_agent ~ 'android|iphone|mobile' then 'Mobile'
      when v_user_agent ~ 'windows|macintosh|linux|cros' then 'Desktop'
    end;
  end if;

  insert into public.kaisa_org_audit_events
    (organization_id, actor_name, actor_role, actor_permissions, action, module, subject, browser, device)
  values (
    p_org,
    coalesce(v_actor_name, case when p_actor is null then 'System' else 'Name unavailable' end),
    v_actor_role, v_actor_permissions, p_action, p_module,
    left(p_subject, 350), v_browser, v_device
  );
end;
$$;

create function kaisa_monitoring_private.capture_org_audit()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := (select auth.uid());
  v_org uuid;
  v_event uuid;
  v_action text;
  v_module text;
  v_subject text;
begin
  if tg_table_name = 'kaisa_org_staff_audit_logs' then
    v_org := new.organization_id;
    v_actor := new.actor_id;
    v_action := pg_catalog.initcap(pg_catalog.replace(new.action, '_', ' '));
    v_module := 'Staff & Permissions';
    select nullif(pg_catalog.btrim(r.full_name), '') into v_subject
      from public.resident_profiles r where r.user_id = new.target_user_id;
    v_subject := coalesce(v_subject, 'Staff access');
  elsif tg_table_name = 'kaisa_attendance_audit_logs' then
    v_event := new.event_id;
    v_actor := new.actor_id;
    v_action := pg_catalog.initcap(pg_catalog.replace(new.action, '_', ' '));
    v_module := 'Attendance';
  elsif tg_table_name = 'kaisa_event_checkin_sessions' then
    v_org := new.organization_id;
    v_action := 'Created';
    v_module := 'Events';
    select coalesce(e.title, 'Event') into v_subject from public.kaisa_events e
      where e.id = new.event_id;
  elsif tg_table_name = 'kaisa_events' then
    if tg_op = 'UPDATE' and old is not distinct from new then return new; end if;
    v_event := old.id;
    v_subject := coalesce(case when tg_op = 'DELETE' then old.title else new.title end, 'Event');
    v_action := case
      when tg_op = 'DELETE' then 'Deleted'
      when new.status is distinct from old.status and new.status = 'published' then 'Published'
      when new.status is distinct from old.status and new.status = 'cancelled' then 'Cancelled'
      else 'Updated' end;
    v_module := 'Events';
  elsif tg_table_name = 'kaisa_organization_profiles' then
    if tg_op = 'UPDATE' and old is not distinct from new then return new; end if;
    v_org := new.organization_id;
    v_action := 'Updated';
    v_module := 'Organization Profile';
    v_subject := 'Public organization profile';
  elsif tg_table_name = 'kaisa_organization_memberships' then
    if new.status is not distinct from old.status or new.status not in ('approved', 'rejected', 'revoked')
      or v_actor is null or new.reviewed_by is distinct from v_actor
      or new.user_id = v_actor then return new; end if;
    v_org := new.organization_id;
    v_action := pg_catalog.initcap(new.status);
    v_module := 'Membership';
    v_subject := 'Membership request';
  elsif tg_table_name = 'kaisa_resident_certificates' then
    v_event := new.event_id;
    v_action := 'Issued';
    v_module := 'Certificates';
    v_subject := coalesce(nullif(new.title, ''), 'Resident certificate');
  elsif tg_table_name = 'admin_assignment_history' then
    v_org := new.organization_id;
    v_actor := new.performed_by;
    v_action := pg_catalog.initcap(pg_catalog.replace(new.action, '_', ' '));
    v_module := 'Admin Assignments';
    v_subject := 'Organization representative';
  end if;

  if v_event is not null then
    if v_subject is null then
      select e.title into v_subject from public.kaisa_events e where e.id = v_event;
    end if;
    for v_org in select distinct s.organization_id from public.kaisa_event_checkin_sessions s where s.event_id = v_event loop
      perform kaisa_monitoring_private.write_org_audit(v_org, v_actor, v_action, v_module, coalesce(v_subject, 'Event'));
    end loop;
  elsif v_org is not null then
    perform kaisa_monitoring_private.write_org_audit(v_org, v_actor, v_action, v_module, coalesce(v_subject, 'Organization activity'));
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return null;
end;
$$;

create trigger kaisa_org_audit_staff after insert on public.kaisa_org_staff_audit_logs
  for each row execute function kaisa_monitoring_private.capture_org_audit();
create trigger kaisa_org_audit_attendance after insert on public.kaisa_attendance_audit_logs
  for each row execute function kaisa_monitoring_private.capture_org_audit();
create trigger kaisa_org_audit_event_created after insert on public.kaisa_event_checkin_sessions
  for each row execute function kaisa_monitoring_private.capture_org_audit();
create trigger kaisa_org_audit_event_edited after update on public.kaisa_events
  for each row execute function kaisa_monitoring_private.capture_org_audit();
create trigger kaisa_org_audit_event_deleted before delete on public.kaisa_events
  for each row execute function kaisa_monitoring_private.capture_org_audit();
create trigger kaisa_org_audit_profile after update on public.kaisa_organization_profiles
  for each row execute function kaisa_monitoring_private.capture_org_audit();
create trigger kaisa_org_audit_profile_created after insert on public.kaisa_organization_profiles
  for each row when (
    new.public_description is not null or new.public_mission is not null or new.public_location is not null
    or new.public_contact_email is not null or new.vision is not null or new.website is not null
    or new.office_hours is not null
  ) execute function kaisa_monitoring_private.capture_org_audit();
create trigger kaisa_org_audit_membership after update on public.kaisa_organization_memberships
  for each row execute function kaisa_monitoring_private.capture_org_audit();
create trigger kaisa_org_audit_certificates after insert on public.kaisa_resident_certificates
  for each row execute function kaisa_monitoring_private.capture_org_audit();
create trigger kaisa_org_audit_admin_assignment after insert on kaisa_monitoring_private.admin_assignment_history
  for each row execute function kaisa_monitoring_private.capture_org_audit();

revoke all on function kaisa_monitoring_private.write_org_audit(uuid,uuid,text,text,text) from public, anon, authenticated;
revoke all on function kaisa_monitoring_private.capture_org_audit() from public, anon, authenticated;

insert into public.kaisa_org_audit_events (organization_id, created_at, actor_name, action, module, subject)
select l.organization_id, l.created_at,
  coalesce(nullif(btrim(actor.full_name), ''), case when l.actor_id is null then 'System' else 'Name unavailable' end),
  initcap(replace(l.action, '_', ' ')), 'Staff & Permissions',
  coalesce(nullif(btrim(target.full_name), ''), 'Staff access')
from public.kaisa_org_staff_audit_logs l
left join public.resident_profiles actor on actor.user_id = l.actor_id
left join public.resident_profiles target on target.user_id = l.target_user_id;

insert into public.kaisa_org_audit_events (organization_id, created_at, actor_name, action, module, subject)
select s.organization_id, l.created_at,
  coalesce(nullif(btrim(actor.full_name), ''), case when l.actor_id is null then 'System' else 'Name unavailable' end),
  initcap(replace(l.action, '_', ' ')), 'Attendance', left(coalesce(e.title, 'Event'), 350)
from public.kaisa_attendance_audit_logs l
join lateral (
  select distinct q.organization_id from public.kaisa_event_checkin_sessions q where q.event_id = l.event_id
) s on true
join public.kaisa_events e on e.id = l.event_id
left join public.resident_profiles actor on actor.user_id = l.actor_id;

alter publication supabase_realtime add table public.kaisa_org_audit_events;


create function public.kaisa_org_audit_feed(
  p_organization_id uuid,
  p_query text default '',
  p_actor text default null,
  p_action text default null,
  p_browser text default null,
  p_from date default null,
  p_to date default null,
  p_offset integer default 0,
  p_limit integer default 8,
  p_through_id bigint default null,
  p_facets boolean default true
) returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_through bigint;
  v_result jsonb;
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'Organization administrator access required' using errcode = '42501';
  end if;
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit not between 1 and 200
    or length(coalesce(p_query, '')) > 160
    or p_from > p_to or p_through_id < 0 then
    raise exception 'Invalid audit filter' using errcode = '22023';
  end if;

  select coalesce(p_through_id, max(e.id), 0) into v_through
    from public.kaisa_org_audit_events e where e.organization_id = p_organization_id;

  with filtered as (
    select e.id, e.created_at, e.actor_name, e.actor_role,
      e.actor_permissions, e.action, e.module, e.subject, e.browser, e.device
    from public.kaisa_org_audit_events e
    where e.organization_id = p_organization_id
      and e.id <= v_through
      and (p_actor is null or e.actor_name = p_actor)
      and (p_action is null or e.action = p_action)
      and (p_browser is null or coalesce(e.browser, 'Not recorded') = p_browser)
      and (p_from is null or e.created_at >= (p_from::timestamp at time zone 'Asia/Manila'))
      and (p_to is null or e.created_at < ((p_to + 1)::timestamp at time zone 'Asia/Manila'))
      and not exists (
        select 1 from pg_catalog.regexp_split_to_table(lower(btrim(coalesce(p_query, ''))), '\s+') t(term)
        where strpos(lower(concat_ws(
          ' ', e.actor_name, e.actor_role, array_to_string(e.actor_permissions, ' '),
          e.action, e.module, e.subject, e.browser, e.device
        )), t.term) = 0
      )
  ), page as (
    select * from filtered order by created_at desc, id desc limit p_limit offset p_offset
  )
  select jsonb_build_object(
    'rows', (select coalesce(jsonb_agg(to_jsonb(page) order by created_at desc, id desc), '[]'::jsonb) from page),
    'total', (select count(*) from filtered),
    'through_id', v_through
  ) into v_result;

  if p_facets then
    v_result := v_result || (
      select jsonb_build_object(
        'actors', coalesce(jsonb_agg(distinct e.actor_name order by e.actor_name), '[]'::jsonb),
        'actions', coalesce(jsonb_agg(distinct e.action order by e.action), '[]'::jsonb),
        'browsers', coalesce(jsonb_agg(distinct coalesce(e.browser, 'Not recorded') order by coalesce(e.browser, 'Not recorded')), '[]'::jsonb)
      )
      from public.kaisa_org_audit_events e
      where e.organization_id = p_organization_id and e.id <= v_through
    );
  end if;
  return v_result;
end;
$$;

revoke all on function public.kaisa_org_audit_feed(uuid,text,text,text,text,date,date,integer,integer,bigint,boolean) from public, anon, authenticated;
grant execute on function public.kaisa_org_audit_feed(uuid,text,text,text,text,date,date,integer,integer,bigint,boolean) to authenticated;

create function public.kaisa_org_record_audit_export(p_organization_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'Organization administrator access required' using errcode = '42501';
  end if;
  perform kaisa_monitoring_private.write_org_audit(
    p_organization_id, (select auth.uid()), 'Exported', 'Audit Logs', 'Organization audit log CSV'
  );
end;
$$;

revoke all on function public.kaisa_org_record_audit_export(uuid) from public, anon, authenticated;
grant execute on function public.kaisa_org_record_audit_export(uuid) to authenticated;

commit;

