create or replace function public.kaisa_admin_reports_v2(
  p_organization_id uuid,
  p_from date,
  p_to date,
  p_event_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_events jsonb;
  v_metrics jsonb;
  v_feedback jsonb;
  v_organization_feedback jsonb;
  v_attendance_trend jsonb;
  v_categories jsonb;
  v_from timestamptz;
  v_until timestamptz;
begin
  if not public.kaisa_org_has_permission(p_organization_id, 'reports.view') then
    raise exception 'KAISA_ORG_PERMISSION_REQUIRED' using errcode = '42501';
  end if;
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 366 then
    raise exception 'KAISA_INVALID_REPORT_DATE_RANGE';
  end if;
  if p_event_id is not null and not exists (
    select 1
    from public.kaisa_event_checkin_sessions s
    where s.organization_id = p_organization_id
      and s.event_id = p_event_id
  ) then
    raise exception 'KAISA_EVENT_NOT_ASSIGNED_TO_ORGANIZATION' using errcode = '42501';
  end if;

  v_from := p_from::timestamp at time zone 'Asia/Manila';
  v_until := (p_to + 1)::timestamp at time zone 'Asia/Manila';

  select coalesce(jsonb_agg(jsonb_build_object(
    'event_id', e.id,
    'event', e.title,
    'category', e.category,
    'status', e.status,
    'starts_at', e.starts_at,
    'ends_at', e.ends_at,
    'location', e.location,
    'capacity', e.capacity,
    'bayanihan_hours', e.bayanihan_hours,
    'registered', (
      select count(*) from public.kaisa_event_registrations r
      where r.event_id = e.id and r.status in ('registered', 'attended')
    ),
    'cancelled', (
      select count(*) from public.kaisa_event_registrations r
      where r.event_id = e.id and r.status = 'cancelled'
    ),
    'checked_in', (
      select count(*) from public.kaisa_event_attendance a
      where a.event_id = e.id
    ),
    'checked_out', (
      select count(*) from public.kaisa_event_attendance a
      where a.event_id = e.id
        and a.checked_out_at is not null
        and a.checked_out_by is not null
    ),
    'turnout_rate', (
      select round(
        count(a.user_id)::numeric * 100
          / nullif((
            select count(*) from public.kaisa_event_registrations r
            where r.event_id = e.id and r.status in ('registered', 'attended')
          ), 0),
        1
      )
      from public.kaisa_event_attendance a
      where a.event_id = e.id
    ),
    'average_rating', (
      select round(avg(f.rating)::numeric, 2)
      from public.kaisa_event_feedback f
      where f.event_id = e.id
    ),
    'feedback_count', (
      select count(*) from public.kaisa_event_feedback f
      where f.event_id = e.id
    ),
    'hours_credited', (
      select coalesce(
        count(*) * e.bayanihan_hours,
        0
      )
      from public.kaisa_event_attendance a
      where a.event_id = e.id
        and a.checked_out_at is not null
        and a.checked_out_by is not null
    )
  ) order by e.starts_at desc), '[]'::jsonb)
  into v_events
  from public.kaisa_events e
  where exists (
    select 1 from public.kaisa_event_checkin_sessions s
    where s.event_id = e.id and s.organization_id = p_organization_id
  )
    and e.starts_at >= v_from
    and e.starts_at < v_until;

  select jsonb_build_object(
    'events', count(*),
    'registered', coalesce(sum((entry.value->>'registered')::bigint), 0),
    'cancelled', coalesce(sum((entry.value->>'cancelled')::bigint), 0),
    'checked_in', coalesce(sum((entry.value->>'checked_in')::bigint), 0),
    'checked_out', coalesce(sum((entry.value->>'checked_out')::bigint), 0),
    'turnout_rate', round(
      coalesce(sum((entry.value->>'checked_in')::numeric), 0) * 100
        / nullif(coalesce(sum((entry.value->>'registered')::numeric), 0), 0),
      1
    ),
    'average_rating', (
      select round(avg(f.rating)::numeric, 2)
      from public.kaisa_event_feedback f
      join public.kaisa_event_checkin_sessions s
        on s.event_id = f.event_id
      join public.kaisa_events e on e.id = f.event_id
      where s.organization_id = p_organization_id
        and e.starts_at >= v_from and e.starts_at < v_until
        and (p_event_id is null or e.id = p_event_id)
    ),
    'feedback_count', (
      select count(*)
      from public.kaisa_event_feedback f
      join public.kaisa_event_checkin_sessions s
        on s.event_id = f.event_id
      join public.kaisa_events e on e.id = f.event_id
      where s.organization_id = p_organization_id
        and e.starts_at >= v_from and e.starts_at < v_until
        and (p_event_id is null or e.id = p_event_id)
    ),
    'hours_credited', coalesce(sum((entry.value->>'hours_credited')::numeric), 0),
    'organization_average_rating', (
      select round(avg(f.rating)::numeric, 2)
      from public.kaisa_organization_feedback f
      where f.organization_id = p_organization_id
        and f.created_at >= v_from and f.created_at < v_until
    ),
    'organization_feedback_count', (
      select count(*)
      from public.kaisa_organization_feedback f
      where f.organization_id = p_organization_id
        and f.created_at >= v_from and f.created_at < v_until
    )
  )
  into v_metrics
  from jsonb_array_elements(v_events) as entry(value);

  select coalesce(jsonb_agg(jsonb_build_object(
    'event_id', latest.event_id,
    'event', latest.title,
    'rating', latest.rating,
    'comment', latest.feedback,
    'created_at', latest.created_at
  ) order by latest.created_at desc), '[]'::jsonb)
  into v_feedback
  from (
    select e.id as event_id, e.title, f.rating, f.feedback, f.created_at
    from public.kaisa_event_feedback f
    join public.kaisa_events e on e.id = f.event_id
    join public.kaisa_event_checkin_sessions s on s.event_id = e.id
    where s.organization_id = p_organization_id
      and e.starts_at >= v_from and e.starts_at < v_until
      and (p_event_id is null or e.id = p_event_id)
    order by f.created_at desc
    limit 100
  ) as latest;

  select coalesce(jsonb_agg(jsonb_build_object(
    'rating', latest.rating,
    'comment', latest.comment,
    'created_at', latest.created_at
  ) order by latest.created_at desc), '[]'::jsonb)
  into v_organization_feedback
  from (
    select f.rating, f.comment, f.created_at
    from public.kaisa_organization_feedback f
    where f.organization_id = p_organization_id
      and f.created_at >= v_from and f.created_at < v_until
    order by f.created_at desc
    limit 50
  ) as latest;

  select coalesce(jsonb_agg(jsonb_build_object(
    'date', daily.report_date,
    'checked_in', daily.checked_in,
    'cumulative', daily.cumulative
  ) order by daily.report_date), '[]'::jsonb)
  into v_attendance_trend
  from (
    select grouped.report_date,
      grouped.checked_in,
      sum(grouped.checked_in) over (order by grouped.report_date) as cumulative
    from (
      select (a.checked_in_at at time zone 'Asia/Manila')::date as report_date,
        count(*) as checked_in
      from public.kaisa_event_attendance a
      join public.kaisa_events e on e.id = a.event_id
      join public.kaisa_event_checkin_sessions s on s.event_id = e.id
      where s.organization_id = p_organization_id
        and e.starts_at >= v_from and e.starts_at < v_until
        and a.checked_in_at >= v_from and a.checked_in_at < v_until
        and (p_event_id is null or e.id = p_event_id)
      group by (a.checked_in_at at time zone 'Asia/Manila')::date
    ) as grouped
  ) as daily;

  select coalesce(jsonb_agg(jsonb_build_object(
    'category', grouped.category,
    'events', grouped.events,
    'registered', grouped.registered,
    'checked_in', grouped.checked_in
  ) order by grouped.category), '[]'::jsonb)
  into v_categories
  from (
    select e.category,
      count(*) as events,
      sum((entry.value->>'registered')::bigint) as registered,
      sum((entry.value->>'checked_in')::bigint) as checked_in
    from jsonb_array_elements(v_events) as entry(value)
    join public.kaisa_events e on e.id = (entry.value->>'event_id')::uuid
    group by e.category
  ) as grouped;

  return jsonb_build_object(
    'generated_at', now(),
    'from', p_from,
    'to', p_to,
    'event_summary', v_events,
    'metrics', v_metrics,
    'recent_feedback', v_feedback,
    'recent_organization_feedback', v_organization_feedback,
    'attendance_trend', v_attendance_trend,
    'category_summary', v_categories
  );
end;
$$;
revoke all on function public.kaisa_admin_reports_v2(uuid, date, date, uuid)
  from public, anon;
grant execute on function public.kaisa_admin_reports_v2(uuid, date, date, uuid)
  to authenticated;

create or replace function public.kaisa_admin_report_attendance_v2(
  p_organization_id uuid,
  p_from date,
  p_to date,
  p_event_id uuid default null,
  p_status text default 'all',
  p_offset integer default 0,
  p_limit integer default 25
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_from timestamptz;
  v_until timestamptz;
  v_total bigint;
  v_rows jsonb;
begin
  if not public.kaisa_org_has_permission(p_organization_id, 'reports.export') then
    raise exception 'KAISA_ORG_PERMISSION_REQUIRED' using errcode = '42501';
  end if;
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 366 then
    raise exception 'KAISA_INVALID_REPORT_DATE_RANGE';
  end if;
  if p_offset is null or p_offset < 0
     or p_limit is null or p_limit not between 1 and 200
     or p_status not in ('all', 'attended', 'registered') then
    raise exception 'KAISA_INVALID_REPORT_PAGE';
  end if;
  if p_event_id is not null and not exists (
    select 1
    from public.kaisa_event_checkin_sessions s
    where s.organization_id = p_organization_id
      and s.event_id = p_event_id
  ) then
    raise exception 'KAISA_EVENT_NOT_ASSIGNED_TO_ORGANIZATION' using errcode = '42501';
  end if;

  v_from := p_from::timestamp at time zone 'Asia/Manila';
  v_until := (p_to + 1)::timestamp at time zone 'Asia/Manila';

  select count(*)
  into v_total
  from public.kaisa_event_registrations r
  join public.kaisa_events e on e.id = r.event_id
  join public.kaisa_event_checkin_sessions s on s.event_id = e.id
  left join public.kaisa_event_attendance a
    on a.event_id = r.event_id and a.user_id = r.user_id
  where s.organization_id = p_organization_id
    and e.starts_at >= v_from and e.starts_at < v_until
    and (p_event_id is null or e.id = p_event_id)
    and r.status in ('registered', 'attended')
    and (
      p_status = 'all'
      or (
        p_status = 'attended'
        and a.checked_out_at is not null
        and a.checked_out_by is not null
      )
      or (p_status = 'registered' and a.id is null)
    );

  select coalesce(jsonb_agg(jsonb_build_object(
    'resident_id', page.user_id,
    'name', page.name,
    'event_id', page.event_id,
    'event', page.title,
    'registration_status', page.registration_status,
    'registered_at', page.registered_at,
    'checked_in_at', page.checked_in_at,
    'checked_out_at', page.checked_out_at,
    'verification', page.verification,
    'hours_credited', page.hours_credited
  ) order by page.starts_at desc, page.registered_at desc), '[]'::jsonb)
  into v_rows
  from (
    select r.user_id,
      trim(concat_ws(' ', p.first_name, p.last_name)) as name,
      e.id as event_id,
      e.title,
      e.starts_at,
      r.status as registration_status,
      r.registered_at,
      a.checked_in_at,
      a.checked_out_at,
      case
        when a.checked_out_at is not null and a.checked_out_by is not null
          then 'Verified attendance'
        when a.checked_in_at is not null then 'Checked in'
        else 'Registered only'
      end as verification,
      case
        when a.checked_out_at is not null and a.checked_out_by is not null
          then e.bayanihan_hours
        else 0
      end as hours_credited
    from public.kaisa_event_registrations r
    join public.kaisa_events e on e.id = r.event_id
    join public.kaisa_event_checkin_sessions s on s.event_id = e.id
    left join public.kaisa_event_attendance a
      on a.event_id = r.event_id and a.user_id = r.user_id
    left join public.resident_profiles p on p.user_id = r.user_id
    where s.organization_id = p_organization_id
      and e.starts_at >= v_from and e.starts_at < v_until
      and (p_event_id is null or e.id = p_event_id)
      and r.status in ('registered', 'attended')
      and (
        p_status = 'all'
        or (
          p_status = 'attended'
          and a.checked_out_at is not null
          and a.checked_out_by is not null
        )
        or (p_status = 'registered' and a.id is null)
      )
    order by e.starts_at desc, r.registered_at desc
    limit p_limit offset p_offset
  ) as page;

  return jsonb_build_object('total', v_total, 'rows', v_rows);
end;
$$;
revoke all on function public.kaisa_admin_report_attendance_v2(
  uuid, date, date, uuid, text, integer, integer
) from public, anon;
grant execute on function public.kaisa_admin_report_attendance_v2(
  uuid, date, date, uuid, text, integer, integer
) to authenticated;

notify pgrst, 'reload schema';
