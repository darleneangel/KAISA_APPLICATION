BEGIN;

CREATE SCHEMA IF NOT EXISTS kaisa_systems_private;
REVOKE ALL ON SCHEMA kaisa_systems_private FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA kaisa_systems_private TO authenticated;

CREATE OR REPLACE FUNCTION kaisa_systems_private.account_directory(
  p_search text DEFAULT NULL,
  p_role text DEFAULT NULL,
  p_status text DEFAULT NULL,
  p_limit integer DEFAULT 20,
  p_offset integer DEFAULT 0
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_search text := lower(btrim(coalesce(p_search, '')));
  v_result jsonb;
BEGIN
  -- Re-read the server-owned role and current session, not client metadata.
  IF v_uid IS NULL OR NOT EXISTS (
    SELECT 1 FROM auth.users u
    JOIN auth.sessions s ON s.user_id = u.id
    WHERE u.id = v_uid
      AND s.id::text = auth.jwt()->>'session_id'
      AND (s.not_after IS NULL OR s.not_after > now())
      AND u.deleted_at IS NULL
      AND (u.banned_until IS NULL OR u.banned_until <= now())
      AND u.raw_app_meta_data->'is_super_admin' = 'true'::jsonb
      AND u.raw_app_meta_data->>'kaisa_lgu_role' = 'lgu_it_admin'
  ) THEN
    RAISE EXCEPTION 'Systems administrator access required' USING ERRCODE = '42501';
  END IF;
  IF char_length(v_search) > 120 OR p_limit IS NULL
      OR p_limit NOT BETWEEN 1 AND 50
      OR p_offset IS NULL OR p_offset < 0
      OR (p_role IS NOT NULL AND p_role NOT IN
        ('systems','community','operations','organization_admin','organization_officer','resident','other'))
      OR (p_status IS NOT NULL AND p_status NOT IN
        ('enabled','suspended','unconfirmed','archived')) THEN
    RAISE EXCEPTION 'Invalid directory filters' USING ERRCODE = '22023';
  END IF;

  WITH membership_roles AS (
    SELECT m.user_id,
      bool_or(m.role = 'Admin') AS is_admin,
      bool_or(m.role = 'Officer') AS is_officer
    FROM public.kaisa_organization_memberships m
    WHERE m.status = 'approved'
    GROUP BY m.user_id
  ), accounts AS (
    SELECT u.id,
      CASE WHEN u.deleted_at IS NOT NULL THEN 'Archived account'
        ELSE coalesce(nullif(btrim(r.full_name), ''),
          nullif(btrim(concat_ws(' ', r.first_name, r.last_name)), ''),
          'Account without profile') END AS display_name,
      CASE WHEN u.deleted_at IS NULL AND strpos(coalesce(u.email,''), '@') > 1
        THEN left(u.email, 1) || '***@' || split_part(u.email, '@', 2)
        ELSE NULL END AS masked_email,
      CASE
        WHEN u.raw_app_meta_data->'is_super_admin' = 'true'::jsonb THEN
          CASE u.raw_app_meta_data->>'kaisa_lgu_role'
            WHEN 'lgu_it_admin' THEN 'systems'
            WHEN 'lgu_verification_admin' THEN 'community'
            WHEN 'lgu_operations_admin' THEN 'operations'
            ELSE 'other' END
        WHEN m.is_admin THEN 'organization_admin'
        WHEN m.is_officer THEN 'organization_officer'
        WHEN r.user_id IS NOT NULL THEN 'resident'
        ELSE 'other' END AS role,
      CASE WHEN u.deleted_at IS NOT NULL THEN 'archived'
        WHEN u.banned_until > now() THEN 'suspended'
        WHEN u.email_confirmed_at IS NULL AND u.phone_confirmed_at IS NULL THEN 'unconfirmed'
        ELSE 'enabled' END AS status,
      u.created_at,
      CASE WHEN u.deleted_at IS NULL THEN u.last_sign_in_at END AS last_sign_in_at
    FROM auth.users u
    LEFT JOIN public.resident_profiles r ON r.user_id = u.id
    LEFT JOIN membership_roles m ON m.user_id = u.id
  ), filtered AS (
    SELECT * FROM accounts a
    WHERE (p_role IS NULL OR a.role = p_role)
      AND (p_status IS NULL OR a.status = p_status)
      AND (v_search = '' OR strpos(lower(a.display_name), v_search) > 0
        OR strpos(lower(coalesce(a.masked_email,'')), v_search) > 0
        OR strpos(a.id::text, v_search) > 0)
  ), page AS (
    SELECT * FROM filtered ORDER BY created_at DESC NULLS LAST, id
    LIMIT p_limit OFFSET p_offset
  )
  SELECT jsonb_build_object(
    'summary', (SELECT jsonb_build_object(
      'total', count(*),
      'enabled', count(*) FILTER (WHERE status = 'enabled'),
      'suspended', count(*) FILTER (WHERE status = 'suspended'),
      'unconfirmed', count(*) FILTER (WHERE status = 'unconfirmed'),
      'archived', count(*) FILTER (WHERE status = 'archived')
    ) FROM accounts),
    'total', (SELECT count(*) FROM filtered),
    'rows', coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.created_at DESC NULLS LAST, p.id)
      FROM page p), '[]'::jsonb)
  ) INTO v_result;
  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION kaisa_systems_private.account_directory(text,text,text,integer,integer)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION kaisa_systems_private.account_directory(text,text,text,integer,integer)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.kaisa_systems_account_directory(
  p_search text DEFAULT NULL,
  p_role text DEFAULT NULL,
  p_status text DEFAULT NULL,
  p_limit integer DEFAULT 20,
  p_offset integer DEFAULT 0
) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT kaisa_systems_private.account_directory(p_search,p_role,p_status,p_limit,p_offset);
$$;

REVOKE ALL ON FUNCTION public.kaisa_systems_account_directory(text,text,text,integer,integer)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.kaisa_systems_account_directory(text,text,text,integer,integer)
  TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
