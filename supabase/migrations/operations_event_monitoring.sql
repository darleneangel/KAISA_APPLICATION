BEGIN;

CREATE OR REPLACE FUNCTION
kaisa_monitoring_private.event_monitoring()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
    result jsonb;
BEGIN
    IF auth.uid() IS NULL OR NOT EXISTS (
        SELECT 1
        FROM auth.users u
        WHERE u.id = auth.uid()
          AND u.raw_app_meta_data->>'kaisa_lgu_role'
              = 'lgu_operations_admin'
          AND u.raw_app_meta_data->'is_super_admin'
              = 'true'::jsonb
          AND u.deleted_at IS NULL
          AND (
              u.banned_until IS NULL
              OR u.banned_until <= now()
          )
    ) THEN
        RAISE EXCEPTION
            'Operations administrator access required'
            USING ERRCODE = '42501';
    END IF;

    SELECT COALESCE(
        jsonb_agg(
            to_jsonb(r)
            ORDER BY r.starts_at, r.id
        ),
        '[]'::jsonb
    )
    INTO result
    FROM (
        SELECT
            e.id,
            e.title,
            e.organization_name,
            e.category,
            e.description,
            e.location,
            e.starts_at,
            e.ends_at,
            e.capacity,
            e.status AS publication_status,
            e.attendance_tracking,
            e.registration_mode,
            e.registration_opens_at,
            e.registration_closes_at,
            e.created_at,
            e.cancellation_reason,

            CASE
                WHEN e.status IN ('cancelled', 'canceled')
                    THEN 'Cancelled'
                WHEN e.status <> 'published'
                    THEN 'Unpublished'
                WHEN e.starts_at IS NULL
                    OR e.ends_at IS NULL
                    OR e.ends_at < e.starts_at
                    THEN 'Schedule unavailable'
                WHEN e.starts_at > now()
                    THEN 'Upcoming'
                WHEN e.ends_at <= now()
                    THEN 'Completed'
                ELSE 'Ongoing'
            END AS schedule_status,

            (
                SELECT COUNT(*)
                FROM public.kaisa_event_registrations g
                WHERE g.event_id = e.id
                  AND g.status IN ('registered', 'attended')
            ) AS registration_count,

            (
                SELECT COUNT(*)
                FROM public.kaisa_event_attendance a
                WHERE a.event_id = e.id
                  AND a.checked_in_at IS NOT NULL
            ) AS attendance_count,

            CASE
                WHEN (
                    SELECT COUNT(*)
                    FROM public.kaisa_organizations o
                    WHERE o.name = e.organization_name
                ) = 1 THEN 'matched'

                WHEN EXISTS (
                    SELECT 1
                    FROM public.kaisa_organizations o
                    WHERE o.name = e.organization_name
                ) THEN 'ambiguous'

                ELSE 'unmatched'
            END AS organization_link_status

        FROM public.kaisa_events e
    ) r;

    RETURN result;
END;
$function$;

REVOKE ALL ON FUNCTION
kaisa_monitoring_private.event_monitoring()
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
kaisa_monitoring_private.event_monitoring()
TO authenticated;


CREATE OR REPLACE FUNCTION
public.kaisa_operations_event_monitoring()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $function$
    SELECT kaisa_monitoring_private.event_monitoring();
$function$;

REVOKE ALL ON FUNCTION
public.kaisa_operations_event_monitoring()
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
public.kaisa_operations_event_monitoring()
TO authenticated;

COMMIT;