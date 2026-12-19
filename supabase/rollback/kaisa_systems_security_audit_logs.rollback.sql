begin;

-- Restore the previous feed while retaining all persisted audit records.
CREATE OR REPLACE FUNCTION kaisa_systems_private.security_logs(p_days integer DEFAULT 30, p_source text DEFAULT NULL::text, p_search text DEFAULT NULL::text, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$

DECLARE
  v_search text := lower(btrim(coalesce(p_search,'')));
  v_result jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM auth.users u JOIN auth.sessions s ON s.user_id=u.id
    WHERE u.id=auth.uid() AND s.id::text=auth.jwt()->>'session_id'
      AND (s.not_after IS NULL OR s.not_after>now())
      AND u.deleted_at IS NULL
      AND (u.banned_until IS NULL OR u.banned_until<=now())
      AND u.raw_app_meta_data->'is_super_admin'='true'::jsonb
      AND u.raw_app_meta_data->>'kaisa_lgu_role'='lgu_it_admin'
  ) THEN
    RAISE EXCEPTION 'Systems administrator access required' USING ERRCODE='42501';
  END IF;
  IF p_days IS NULL OR p_days NOT IN (7,30,90)
    OR (p_source IS NOT NULL AND p_source NOT IN ('auth','staff','accounts'))
    OR char_length(v_search)>100 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 50
    OR p_offset IS NULL OR p_offset<0 THEN
    RAISE EXCEPTION 'Invalid log filters' USING ERRCODE='22023';
  END IF;

  WITH records AS (
    SELECT 'auth'::text AS source, a.id::text AS event_id, a.created_at,
      CASE WHEN a.payload->>'action' ~ '^[a-zA-Z0-9_. -]{1,100}$'
        THEN a.payload->>'action' ELSE 'unclassified' END AS action,
      CASE WHEN coalesce(a.payload->>'actor_id',a.payload->>'user_id') ~*
        '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        THEN coalesce(a.payload->>'actor_id',a.payload->>'user_id') ELSE NULL END AS actor_id,
      NULL::text AS target_id, NULL::text AS organization_id, NULL::text AS reason, NULL::text AS previous_status, NULL::text AS new_status
    FROM auth.audit_log_entries a
    WHERE a.created_at >= now()-make_interval(days=>p_days)
    UNION ALL
    SELECT 'staff', s.id::text, s.created_at,
      CASE WHEN s.action ~ '^[a-zA-Z0-9_. -]{1,100}$' THEN s.action ELSE 'unclassified' END,
      s.actor_id::text,s.target_user_id::text,s.organization_id::text,null::text,null::text,null::text
    FROM public.kaisa_org_staff_audit_logs s
    WHERE s.created_at >= now()-make_interval(days=>p_days)
    UNION ALL
    SELECT 'accounts', h.id::text,h.created_at,h.action,h.actor_id::text,
      h.account_id::text,null::text,h.reason,h.previous_status,h.new_status
    FROM kaisa_systems_private.account_lifecycle h
    WHERE h.created_at >= now()-make_interval(days=>p_days)
  ), filtered AS (
    SELECT * FROM records r
    WHERE (p_source IS NULL OR r.source=p_source)
      AND (v_search='' OR strpos(lower(r.action),v_search)>0
        OR strpos(lower(coalesce(r.actor_id,'')),v_search)>0)
  ), page AS (
    SELECT * FROM filtered
    ORDER BY created_at DESC,source,event_id
    LIMIT p_limit OFFSET p_offset
  )
  SELECT jsonb_build_object(
    'summary',(SELECT jsonb_build_object(
      'total',count(*),'auth',count(*) FILTER(WHERE source='auth'),
      'staff',count(*) FILTER(WHERE source='staff'), 'accounts',count(*) FILTER(WHERE source='accounts')
    ) FROM records),
    'total',(SELECT count(*) FROM filtered),
    'rows',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.created_at DESC,p.source,p.event_id) FROM page p),'[]'::jsonb),
    'as_of',now()
  ) INTO v_result;
  RETURN v_result;
END;

$function$;

CREATE OR REPLACE FUNCTION public.kaisa_systems_security_logs(p_days integer DEFAULT 30, p_source text DEFAULT NULL::text, p_search text DEFAULT NULL::text, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$ SELECT kaisa_systems_private.security_logs(p_days,p_source,p_search,p_limit,p_offset); $function$;

revoke all on function public.kaisa_systems_log_audit_export() from public, anon, authenticated;
revoke all on function kaisa_systems_private.log_audit_export() from public, anon, authenticated;

notify pgrst, 'reload schema';
commit;