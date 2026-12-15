begin;

-- Parenthesize JSON extraction before removing the legacy metric keys.
CREATE OR REPLACE FUNCTION public.kaisa_admin_reports_v3(p_organization_id uuid, p_from date, p_to date, p_event_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    (v_data->'metrics') - array['checked_in', 'checked_out', 'hours_credited']::text[]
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
$function$;

commit;