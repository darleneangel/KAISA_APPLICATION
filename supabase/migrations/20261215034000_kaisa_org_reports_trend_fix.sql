create or replace function public.kaisa_admin_reports_v4(
  p_organization_id uuid,
  p_from date,
  p_to date,
  p_event_id uuid default null,
  p_event_status text default 'all'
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
  v_feedback jsonb;
  v_trend jsonb;
  v_categories jsonb;
  v_distribution jsonb;
  v_certificates bigint;
  v_from timestamptz;
  v_until timestamptz;
begin
  if p_event_status not in ('all', 'completed', 'ongoing', 'upcoming') then
    raise exception 'KAISA_INVALID_EVENT_STATUS';
  end if;

  v_data := public.kaisa_admin_reports_v3(
    p_organization_id, p_from, p_to, p_event_id
  );
  v_from := p_from::timestamp at time zone 'Asia/Manila';
  v_until := (p_to + 1)::timestamp at time zone 'Asia/Manila';

  select coalesce(jsonb_agg(event.value order by event.value->>'starts_at' desc), '[]'::jsonb)
  into v_events
  from jsonb_array_elements(coalesce(v_data->'event_summary', '[]'::jsonb))
    as event(value)
  where p_event_status = 'all'
    or (
      p_event_status = 'completed'
      and event.value->>'status' != 'cancelled'
      and (event.value->>'ends_at')::timestamptz < now()
    )
    or (
      p_event_status = 'ongoing'
      and event.value->>'status' != 'cancelled'
      and (event.value->>'starts_at')::timestamptz <= now()
      and (event.value->>'ends_at')::timestamptz >= now()
    )
    or (
      p_event_status = 'upcoming'
      and event.value->>'status' != 'cancelled'
      and (event.value->>'starts_at')::timestamptz > now()
    );

  select jsonb_build_object(
    'events', count(*),
    'registered', coalesce(sum((event.value->>'registered')::bigint), 0),
    'cancelled', coalesce(sum((event.value->>'cancelled')::bigint), 0),
    'attended', coalesce(sum((event.value->>'attended')::bigint), 0),
    'turnout_rate', round(
      coalesce(sum((event.value->>'attended')::numeric), 0) * 100
        / nullif(coalesce(sum((event.value->>'registered')::numeric), 0), 0),
      1
    ),
    'average_rating', (
      select round(
        sum((event.value->>'average_rating')::numeric
            * (event.value->>'feedback_count')::numeric)
        / nullif(sum((event.value->>'feedback_count')::numeric), 0),
        2
      )
      from jsonb_array_elements(v_events) as event(value)
      where nullif(event.value->>'average_rating', '') is not null
    ),
    'feedback_count', coalesce(sum((event.value->>'feedback_count')::bigint), 0),
    'hours_credited', coalesce(sum((event.value->>'hours_credited')::numeric), 0),
    'organization_average_rating',
      v_data->'metrics'->'organization_average_rating',
    'organization_feedback_count',
      v_data->'metrics'->'organization_feedback_count'
  )
  into v_metrics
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
    and (p_event_id is null or e.id = p_event_id)
    and (
      p_event_status = 'all'
      or (
        p_event_status = 'completed' and e.status != 'cancelled'
        and e.ends_at < now()
      )
      or (
        p_event_status = 'ongoing' and e.status != 'cancelled'
        and e.starts_at <= now() and e.ends_at >= now()
      )
      or (
        p_event_status = 'upcoming' and e.status != 'cancelled'
        and e.starts_at > now()
      )
    );

  v_metrics := v_metrics || jsonb_build_object(
    'certificates_issued', v_certificates,
    'certificate_coverage_rate', round(
      v_certificates::numeric
        * 100 / nullif((v_metrics->>'attended')::numeric, 0),
      1
    )
  );

  select coalesce(jsonb_agg(jsonb_build_object(
    'date', trend.report_date,
    'attendance', trend.attendance,
    'cumulative', trend.cumulative
  ) order by trend.report_date), '[]'::jsonb)
  into v_trend
  from (
    select grouped.report_date,
      grouped.attendance,
      sum(grouped.attendance) over (
        order by grouped.report_date
      ) as cumulative
    from (
      select (a.checked_in_at at time zone 'Asia/Manila')::date as report_date,
        count(*) as attendance
      from public.kaisa_event_attendance a
      join public.kaisa_events e on e.id = a.event_id
      where exists (
        select 1
        from public.kaisa_event_checkin_sessions s
        where s.event_id = e.id and s.organization_id = p_organization_id
      )
        and e.starts_at >= v_from and e.starts_at < v_until
        and a.checked_in_at >= v_from and a.checked_in_at < v_until
        and (p_event_id is null or e.id = p_event_id)
        and (
          p_event_status = 'all'
          or (
            p_event_status = 'completed' and e.status != 'cancelled'
            and e.ends_at < now()
          )
          or (
            p_event_status = 'ongoing' and e.status != 'cancelled'
            and e.starts_at <= now() and e.ends_at >= now()
          )
          or (
            p_event_status = 'upcoming' and e.status != 'cancelled'
            and e.starts_at > now()
          )
        )
      group by (a.checked_in_at at time zone 'Asia/Manila')::date
    ) as grouped
  ) as trend;

  select coalesce(jsonb_agg(jsonb_build_object(
    'category', grouped.category,
    'events', grouped.events,
    'registered', grouped.registered,
    'attended', grouped.attended
  ) order by grouped.category), '[]'::jsonb)
  into v_categories
  from (
    select coalesce(event.value->>'category', 'Uncategorized') as category,
      count(*) as events,
      sum((event.value->>'registered')::bigint) as registered,
      sum((event.value->>'attended')::bigint) as attended
    from jsonb_array_elements(v_events) as event(value)
    group by coalesce(event.value->>'category', 'Uncategorized')
  ) as grouped;

  select coalesce(jsonb_agg(feedback.value order by feedback.value->>'created_at' desc), '[]'::jsonb)
  into v_feedback
  from jsonb_array_elements(
    coalesce(v_data->'recent_feedback', '[]'::jsonb)
  ) as feedback(value)
  where exists (
    select 1
    from jsonb_array_elements(v_events) as event(value)
    where event.value->>'event_id' = feedback.value->>'event_id'
  );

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
      and (
        p_event_status = 'all'
        or (
          p_event_status = 'completed' and e.status != 'cancelled'
          and e.ends_at < now()
        )
        or (
          p_event_status = 'ongoing' and e.status != 'cancelled'
          and e.starts_at <= now() and e.ends_at >= now()
        )
        or (
          p_event_status = 'upcoming' and e.status != 'cancelled'
          and e.starts_at > now()
        )
      )
    group by f.rating
  ) as review_counts on review_counts.rating = ratings.rating;

  return (v_data - 'event_summary' - 'metrics' - 'attendance_trend'
    - 'category_summary' - 'recent_feedback' - 'rating_distribution')
    || jsonb_build_object(
      'event_summary', v_events,
      'metrics', v_metrics,
      'attendance_trend', v_trend,
      'category_summary', v_categories,
      'recent_feedback', v_feedback,
      'rating_distribution', v_distribution
    );
end;
$$;

revoke all on function public.kaisa_admin_reports_v4(
  uuid, date, date, uuid, text
) from public, anon;
grant execute on function public.kaisa_admin_reports_v4(
  uuid, date, date, uuid, text
) to authenticated;

notify pgrst, 'reload schema';
