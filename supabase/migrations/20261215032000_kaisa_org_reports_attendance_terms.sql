create or replace function public.kaisa_admin_reports_v3(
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
  v_data jsonb;
  v_events jsonb;
  v_metrics jsonb;
  v_trend jsonb;
  v_categories jsonb;
  v_distribution jsonb;
  v_certificates bigint;
  v_attended bigint;
  v_hours numeric;
  v_from timestamptz;
  v_until timestamptz;
begin
  v_data := public.kaisa_admin_reports_v2(
    p_organization_id, p_from, p_to, p_event_id
  );
  v_from := p_from::timestamp at time zone 'Asia/Manila';
  v_until := (p_to + 1)::timestamp at time zone 'Asia/Manila';

  select coalesce(jsonb_agg(
    (event.value - 'checked_in' - 'checked_out') || jsonb_build_object(
      'attended', coalesce((event.value->>'checked_in')::bigint, 0),
      'hours_credited',
        coalesce((event.value->>'checked_in')::numeric, 0)
        * coalesce((event.value->>'bayanihan_hours')::numeric, 0)
    )
    order by event.value->>'starts_at' desc
  ), '[]'::jsonb)
  into v_events
  from jsonb_array_elements(coalesce(v_data->'event_summary', '[]'::jsonb))
    as event(value);

  select
    coalesce(sum((event.value->>'attended')::bigint), 0),
    coalesce(sum(
      (event.value->>'attended')::numeric
      * coalesce((event.value->>'bayanihan_hours')::numeric, 0)
    ), 0)
  into v_attended, v_hours
  from jsonb_array_elements(v_events) as event(value);

  select count(*)
  into v_certificates
  from public.kaisa_resident_certificates c
  join public.kaisa_events e on e.id = c.event_id
  where exists (
    select 1
    from public.kaisa_event_checkin_sessions s
    where s.event_id = e.id and s.organization_id = p_organization_id
  )
    and e.starts_at >= v_from and e.starts_at < v_until
    and c.issued_at >= v_from and c.issued_at < v_until
    and (p_event_id is null or e.id = p_event_id);

  v_metrics := (
    v_data->'metrics' - 'checked_in' - 'checked_out' - 'hours_credited'
  ) || jsonb_build_object(
    'attended', v_attended,
    'hours_credited', v_hours,
    'certificates_issued', v_certificates,
    'certificate_coverage_rate', round(
      v_certificates::numeric * 100 / nullif(v_attended, 0),
      1
    )
  );

  select coalesce(jsonb_agg(
    (row.value - 'checked_in') || jsonb_build_object(
      'attendance', row.value->'checked_in'
    )
    order by row.value->>'date'
  ), '[]'::jsonb)
  into v_trend
  from jsonb_array_elements(
    coalesce(v_data->'attendance_trend', '[]'::jsonb)
  ) as row(value);

  select coalesce(jsonb_agg(
    (row.value - 'checked_in') || jsonb_build_object(
      'attended', row.value->'checked_in'
    )
    order by row.value->>'category'
  ), '[]'::jsonb)
  into v_categories
  from jsonb_array_elements(
    coalesce(v_data->'category_summary', '[]'::jsonb)
  ) as row(value);

  select coalesce(jsonb_agg(jsonb_build_object(
    'rating', ratings.rating,
    'count', coalesce(review_counts.count, 0)
  ) order by ratings.rating), '[]'::jsonb)
  into v_distribution
  from generate_series(1, 5) as ratings(rating)
  left join (
    select f.rating, count(*) as count
    from public.kaisa_event_feedback f
    join public.kaisa_events e on e.id = f.event_id
    where exists (
      select 1
      from public.kaisa_event_checkin_sessions s
      where s.event_id = e.id and s.organization_id = p_organization_id
    )
      and e.starts_at >= v_from and e.starts_at < v_until
      and (p_event_id is null or e.id = p_event_id)
    group by f.rating
  ) as review_counts on review_counts.rating = ratings.rating;

  return (v_data - 'event_summary' - 'metrics' - 'attendance_trend'
    - 'category_summary') || jsonb_build_object(
      'event_summary', v_events,
      'metrics', v_metrics,
      'attendance_trend', v_trend,
      'category_summary', v_categories,
      'rating_distribution', v_distribution
    );
end;
$$;

create or replace function public.kaisa_admin_report_attendance_v3(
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
  join public.kaisa_event_checkin_sessions s
    on s.event_id = e.id and s.organization_id = p_organization_id
  left join public.kaisa_event_attendance a
    on a.event_id = r.event_id and a.user_id = r.user_id
  where e.starts_at >= v_from and e.starts_at < v_until
    and (p_event_id is null or e.id = p_event_id)
    and r.status in ('registered', 'attended')
    and (
      p_status = 'all'
      or (
        p_status = 'attended'
        and a.checked_in_at is not null
        and a.checked_in_by is not null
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
    'attendance_at', page.attendance_at,
    'verification', page.verification,
    'status', page.status,
    'hours_credited', page.hours_credited
  ) order by page.starts_at desc, page.registered_at desc), '[]'::jsonb)
  into v_rows
  from (
    select r.user_id,
      coalesce(
        nullif(btrim(concat_ws(' ', p.first_name, p.last_name)), ''),
        nullif(btrim(p.full_name), ''),
        'KAISA Resident'
      ) as name,
      e.id as event_id,
      e.title,
      e.starts_at,
      r.status as registration_status,
      r.registered_at,
      a.checked_in_at as attendance_at,
      case
        when a.checked_in_at is not null and a.checked_in_by is not null
          then 'Attendance verified'
        else 'Pending attendance'
      end as verification,
      case
        when a.checked_in_at is not null and a.checked_in_by is not null
          then 'Attended'
        else 'Registered'
      end as status,
      case
        when a.checked_in_at is not null and a.checked_in_by is not null
          then e.bayanihan_hours
        else 0
      end as hours_credited
    from public.kaisa_event_registrations r
    join public.kaisa_events e on e.id = r.event_id
    join public.kaisa_event_checkin_sessions s
      on s.event_id = e.id and s.organization_id = p_organization_id
    left join public.kaisa_event_attendance a
      on a.event_id = r.event_id and a.user_id = r.user_id
    left join public.resident_profiles p on p.user_id = r.user_id
    where e.starts_at >= v_from and e.starts_at < v_until
      and (p_event_id is null or e.id = p_event_id)
      and r.status in ('registered', 'attended')
      and (
        p_status = 'all'
        or (
          p_status = 'attended'
          and a.checked_in_at is not null
          and a.checked_in_by is not null
        )
        or (p_status = 'registered' and a.id is null)
      )
    order by e.starts_at desc, r.registered_at desc
    limit p_limit offset p_offset
  ) as page;

  return jsonb_build_object('total', v_total, 'rows', v_rows);
end;
$$;

revoke all on function public.kaisa_admin_reports_v2(uuid, date, date, uuid)
  from public, anon, authenticated;
revoke all on function public.kaisa_admin_report_attendance_v2(
  uuid, date, date, uuid, text, integer, integer
) from public, anon, authenticated;
revoke all on function public.kaisa_admin_reports_v3(uuid, date, date, uuid)
  from public, anon;
revoke all on function public.kaisa_admin_report_attendance_v3(
  uuid, date, date, uuid, text, integer, integer
) from public, anon;
grant execute on function public.kaisa_admin_reports_v3(uuid, date, date, uuid)
  to authenticated;
grant execute on function public.kaisa_admin_report_attendance_v3(
  uuid, date, date, uuid, text, integer, integer
) to authenticated;

notify pgrst, 'reload schema';
