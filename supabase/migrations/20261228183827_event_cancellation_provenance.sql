begin;

-- Older organization cancellations have no event-linked decision record.
-- Record exact provenance for future organization cancellations only.
create table kaisa_monitoring_private.event_org_cancellations (
  event_id uuid primary key,
  organization_id uuid not null,
  actor_id uuid not null,
  reason text not null,
  remarks text,
  created_at timestamptz not null default clock_timestamp()
);
alter table kaisa_monitoring_private.event_org_cancellations enable row level security;
revoke all on kaisa_monitoring_private.event_org_cancellations from public, anon, authenticated;

create or replace function public.kaisa_admin_cancel_event(
  p_organization_id uuid, p_event_id uuid, p_reason text
) returns void language plpgsql security definer set search_path = '' as $$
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
  select e.* into v_event from public.kaisa_events e
  join public.kaisa_event_checkin_sessions s on s.event_id=e.id
  where e.id=p_event_id and s.organization_id=p_organization_id
  for update of e,s;
  if not found then
    raise exception 'KAISA_EVENT_NOT_ASSIGNED_TO_ORGANIZATION' using errcode = '42501';
  end if;
  if v_event.status not in ('draft','published') then
    raise exception 'KAISA_EVENT_ALREADY_CANCELLED';
  end if;
  if v_event.starts_at <= now() or exists (
    select 1 from public.kaisa_event_attendance a where a.event_id=p_event_id
  ) then
    raise exception 'KAISA_CANNOT_CANCEL_STARTED_EVENT';
  end if;
  update public.kaisa_events set status='cancelled',
    cancellation_reason=coalesce(v_reason,'Cancelled by organization administrator.')
  where id=p_event_id;
  update public.kaisa_event_checkin_sessions set active=false
  where event_id=p_event_id and organization_id=p_organization_id;
  insert into kaisa_monitoring_private.event_org_cancellations
    (event_id,organization_id,actor_id,reason,remarks)
  values (p_event_id,p_organization_id,auth.uid(),
    coalesce(v_reason,'Cancelled by organization administrator.'),v_reason);
end;
$$;
revoke all on function public.kaisa_admin_cancel_event(uuid,uuid,text) from public,anon;
grant execute on function public.kaisa_admin_cancel_event(uuid,uuid,text) to authenticated;

create or replace function kaisa_monitoring_private.event_cancellation(p_event uuid)
returns jsonb language sql stable security definer set search_path='' as $$
  select case when e.status <> 'cancelled' then null
    when l.id is not null then jsonb_build_object(
      'source','lgu_operations','reason',l.reason,'decided_at',l.created_at,
      'remarks',null)
    when o.event_id is not null then jsonb_build_object(
      'source','organization_admin','reason',o.reason,'decided_at',o.created_at,
      'remarks',o.remarks)
    else jsonb_build_object(
      'source','unrecorded','reason',e.cancellation_reason,
      'decided_at',null,'remarks',null)
    end
  from public.kaisa_events e
  left join lateral (
    select d.id,d.reason,d.created_at
    from kaisa_monitoring_private.event_decisions d
    where d.event_id=e.id and d.action='cancel'
    order by d.id desc limit 1
  ) l on true
  left join kaisa_monitoring_private.event_org_cancellations o on o.event_id=e.id
  where e.id=p_event
$$;
revoke all on function kaisa_monitoring_private.event_cancellation(uuid)
  from public,anon,authenticated;

create function public.kaisa_operations_event_organizations()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  perform kaisa_monitoring_private.require_operations_moderation();
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'event_id', links.event_id,
      'organization_name', links.organization_name
    ) order by links.event_id, links.organization_name)
    from (
      select distinct s.event_id, o.name as organization_name
      from public.kaisa_event_checkin_sessions s
      join public.kaisa_organizations o on o.id=s.organization_id
    ) links
  ), '[]'::jsonb);
end;
$$;
revoke all on function public.kaisa_operations_event_organizations()
  from public,anon,authenticated;
grant execute on function public.kaisa_operations_event_organizations()
  to authenticated;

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
      'cancellation_reason', e.cancellation_reason,
      'cancellation', kaisa_monitoring_private.event_cancellation(e.id)
    ) order by e.starts_at asc)
    from public.kaisa_events e
    where exists (
      select 1 from public.kaisa_event_checkin_sessions s
      where s.event_id = e.id and s.organization_id = p_organization_id
    )
  ), '[]'::jsonb);
end;
$$;


notify pgrst, 'reload schema';
commit;
