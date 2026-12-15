begin;

create or replace function kaisa_monitoring_private.operations_dashboard(p_organization_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform kaisa_monitoring_private.require_operations_moderation();
  if p_organization_id is not null and not exists (
    select 1 from public.kaisa_organizations where id = p_organization_id
  ) then
    raise exception 'Organization unavailable' using errcode = 'P0002';
  end if;

  return (
    with event_owners as (
      select event_id, (array_agg(distinct organization_id))[1] as organization_id
      from public.kaisa_event_checkin_sessions
      where organization_id is not null
      group by event_id having count(distinct organization_id) = 1
    ), events as (
      select e.id, s.organization_id, e.title, e.status, e.starts_at, e.ends_at
      from event_owners s join public.kaisa_events e on e.id = s.event_id
      where e.status = 'published'
        and (p_organization_id is null or s.organization_id = p_organization_id)
    ), registrations as (
      select r.event_id, count(distinct r.user_id) as total
      from public.kaisa_event_registrations r join events e on e.id = r.event_id
      where r.status in ('registered','attended')
      group by r.event_id
    ), attendance as (
      select a.event_id, count(distinct a.user_id) as total
      from public.kaisa_event_attendance a join events e on e.id = a.event_id
      where a.checked_in_at is not null
      group by a.event_id
    ), event_rows as (
      select e.*, coalesce(r.total,0) as registrations, coalesce(a.total,0) as check_ins
      from events e left join registrations r on r.event_id = e.id
      left join attendance a on a.event_id = e.id
    ), event_totals as (
      select organization_id, count(*) as event_count, sum(registrations) as registrations, sum(check_ins) as check_ins
      from event_rows group by organization_id
    ), reviews as (
      select e.organization_id, e.title as event_title, f.rating, f.feedback, f.created_at, e.id as event_id
      from public.kaisa_event_feedback f join events e on e.id = f.event_id
    ), ratings as (
      select organization_id, avg(rating) as average_rating, count(*) as rating_count
      from reviews group by organization_id
    ), directory as (
      select o.id, o.name, o.category, o.location, o.status,
        coalesce(e.event_count,0) as event_count, coalesce(e.registrations,0) as registrations,
        coalesce(e.check_ins,0) as check_ins, r.average_rating, coalesce(r.rating_count,0) as rating_count,
        (select count(distinct m.user_id) from public.kaisa_organization_memberships m
         where m.organization_id = o.id and m.status = 'approved') as memberships,
        (select count(*) from public.kaisa_organization_follows f where f.organization_id = o.id) as followers
      from public.kaisa_organizations o
      left join event_totals e on e.organization_id = o.id
      left join ratings r on r.organization_id = o.id
      where p_organization_id is null or o.id = p_organization_id
    )
    select case when p_organization_id is null then jsonb_build_object(
      'refreshed_at',statement_timestamp(),
      'organizations',coalesce((select jsonb_agg(to_jsonb(d) order by lower(d.name), d.id) from directory d),'[]'::jsonb),
      'unlinked_events',(select count(*) from public.kaisa_events e
        where e.status='published' and not exists(select 1 from event_owners s where s.event_id=e.id))
    ) else jsonb_build_object(
      'organization',(
        select to_jsonb(d) || jsonb_build_object(
          'description',o.description,'mission',o.mission,'contact_email',o.contact_email,
          'website',p.website,'vision',p.vision,
          'upcoming_events',(select count(*) from event_rows e where e.starts_at > statement_timestamp()),
          'pending_requests',(select count(*) from public.kaisa_organization_memberships m
            where m.organization_id = d.id and m.status = 'pending'),
          'administrators',(select count(*) from public.kaisa_organization_memberships m
            where m.organization_id = d.id and m.status = 'approved' and m.role = 'Admin'),
          'staff_designations',(select count(*) from public.kaisa_org_staff_designations s
            where s.organization_id = d.id),
          'announcements',(select count(*) from public.kaisa_org_announcements a
            where a.organization_id = d.id)
        )
        from directory d join public.kaisa_organizations o on o.id = d.id
        left join public.kaisa_organization_profiles p on p.organization_id = d.id
      ),
      'events',coalesce((select jsonb_agg(to_jsonb(display) order by display.starts_at desc, display.id) from (
        select id,title,starts_at,registrations,check_ins,
          case when ends_at <= statement_timestamp() then 'Completed'
               when starts_at <= statement_timestamp() then 'Ongoing' else 'Upcoming' end as status
        from event_rows order by starts_at desc, id limit 10
      ) display),'[]'::jsonb),
      'distribution',coalesce((select jsonb_object_agg(s.rating,s.total) from (
        select rating, count(*) as total from reviews group by rating
      ) s),'{}'::jsonb),
      'feedback',coalesce((select jsonb_agg(to_jsonb(display) order by display.created_at desc, display.event_id) from (
        select event_id,event_title,rating,feedback,created_at
        from reviews where nullif(btrim(feedback),'') is not null
        order by created_at desc, event_id limit 12
      ) display),'[]'::jsonb)
    ) end
  );
end;
$$;

create or replace function public.kaisa_operations_dashboard(p_organization_id uuid default null)
returns jsonb
language sql stable security invoker set search_path = ''
as $$ select kaisa_monitoring_private.operations_dashboard(p_organization_id); $$;

revoke all on function public.kaisa_operations_dashboard(uuid),
  kaisa_monitoring_private.operations_dashboard(uuid) from public,anon,authenticated;
grant usage on schema kaisa_monitoring_private to authenticated;
grant execute on function public.kaisa_operations_dashboard(uuid),
  kaisa_monitoring_private.operations_dashboard(uuid) to authenticated;
notify pgrst, 'reload schema';
commit;
