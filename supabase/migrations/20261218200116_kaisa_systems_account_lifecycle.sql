begin;

create table kaisa_systems_private.account_lifecycle (
  revision bigint generated always as identity primary key,
  id uuid not null default gen_random_uuid() unique,
  account_id uuid not null,
  actor_id uuid not null,
  action text not null check(action in ('suspend','reactivate','archive')),
  previous_status text not null,
  new_status text not null,
  reason text not null check(length(reason) between 5 and 1000),
  created_at timestamptz not null default clock_timestamp()
);
create index account_lifecycle_subject on kaisa_systems_private.account_lifecycle(account_id, revision desc);
alter table kaisa_systems_private.account_lifecycle enable row level security;
revoke all on kaisa_systems_private.account_lifecycle from public, anon, authenticated;

create function kaisa_systems_private.require_account_admin()
returns void language plpgsql stable security definer set search_path = ''
as $$
begin
  if not exists (
    select 1 from auth.users u join auth.sessions s on s.user_id=u.id
    where u.id=auth.uid() and s.id::text=auth.jwt()->>'session_id'
      and (s.not_after is null or s.not_after>now())
      and u.deleted_at is null and coalesce(u.banned_until,'-infinity')<=now()
      and u.raw_app_meta_data->'is_super_admin'='true'::jsonb
      and u.raw_app_meta_data->>'kaisa_lgu_role'='lgu_it_admin'
  ) then raise exception 'Systems administrator access required' using errcode='42501'; end if;
end;
$$;
revoke all on function kaisa_systems_private.require_account_admin() from public, anon, authenticated;

create function kaisa_systems_private.account_transition(p_id uuid,p_action text,p_expected_status text,p_reason text,p_days integer)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  target auth.users%rowtype;
  before_status text;
  after_status text;
  reason text := btrim(coalesce(p_reason,''));
begin
  perform kaisa_systems_private.require_account_admin();
  if p_action is null or p_action not in ('suspend','archive','reactivate')
     or length(reason) not between 5 and 1000
     or (p_days is not null and (p_action <> 'suspend' or p_days not in (7,30))) then
    raise exception 'Invalid lifecycle action' using errcode='22023';
  end if;
  if p_id=auth.uid() then raise exception 'Cannot change your own account access' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('kaisa.systems.account.lifecycle',0));
  -- Recheck under the lock in case this administrator was restricted while waiting.
  perform kaisa_systems_private.require_account_admin();
  select * into target from auth.users where id=p_id for update;
  if not found or target.deleted_at is not null or exists(
    select 1 from kaisa_systems_private.account_lifecycle h where h.account_id=p_id and h.new_status='archived'
  ) then raise exception 'Account unavailable' using errcode='42501'; end if;
  before_status := case when target.banned_until>now() then 'suspended'
    when target.email_confirmed_at is null and target.phone_confirmed_at is null then 'unconfirmed' else 'enabled' end;
  if before_status is distinct from p_expected_status or (p_action='reactivate' and before_status<>'suspended')
    or (p_action='suspend' and before_status='suspended') then
    raise exception 'Account status changed or transition is invalid' using errcode='40001';
  end if;
  if p_action in ('suspend','archive') and target.raw_app_meta_data->>'kaisa_lgu_role'='lgu_it_admin'
    and target.raw_app_meta_data->'is_super_admin'='true'::jsonb and not exists (
      select 1 from auth.users u where u.id<>p_id and u.deleted_at is null
        and coalesce(u.banned_until,'-infinity')<=now()
        and (u.email_confirmed_at is not null or u.phone_confirmed_at is not null)
        and u.raw_app_meta_data->>'kaisa_lgu_role'='lgu_it_admin'
        and u.raw_app_meta_data->'is_super_admin'='true'::jsonb
    ) then raise exception 'Cannot disable the last Systems administrator' using errcode='42501'; end if;
  after_status := case p_action when 'archive' then 'archived' when 'suspend' then 'suspended'
    else case when target.email_confirmed_at is null and target.phone_confirmed_at is null then 'unconfirmed' else 'enabled' end end;
  update auth.users set banned_until = case
    when p_action='reactivate' then null
    when p_action='suspend' and p_days is not null then now()+make_interval(days=>p_days)
    else '9999-01-01 00:00:00+00'::timestamptz end,
    updated_at=now() where id=p_id;
  -- Session rows are authentication credentials, not business records.
  delete from auth.sessions where user_id=p_id;
  insert into kaisa_systems_private.account_lifecycle(account_id,actor_id,action,previous_status,new_status,reason)
    values(p_id,auth.uid(),p_action,before_status,after_status,reason);
end;
$$;

create function kaisa_systems_private.account_history(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare result jsonb;
begin
  perform kaisa_systems_private.require_account_admin();
  select coalesce(jsonb_agg(jsonb_build_object(
    'created_at',h.created_at,'previous_status',h.previous_status,'new_status',h.new_status,
    'reason',h.reason,'administrator',nullif(btrim(u.raw_user_meta_data->>'full_name'),'')
  ) order by h.revision desc),'[]'::jsonb) into result
  from kaisa_systems_private.account_lifecycle h left join auth.users u on u.id=h.actor_id
  where h.account_id=p_id;
  return result;
end;
$$;

create function public.kaisa_systems_account_transition(p_id uuid,p_action text,p_expected_status text,p_reason text,p_days integer default null)
returns void language sql security invoker set search_path = ''
as $$ select kaisa_systems_private.account_transition(p_id,p_action,p_expected_status,p_reason,p_days) $$;
create function public.kaisa_systems_account_history(p_id uuid)
returns jsonb language sql stable security invoker set search_path = ''
as $$ select kaisa_systems_private.account_history(p_id) $$;
revoke all on function public.kaisa_systems_account_transition(uuid,text,text,text,integer), public.kaisa_systems_account_history(uuid),
  kaisa_systems_private.account_transition(uuid,text,text,text,integer), kaisa_systems_private.account_history(uuid)
  from public,anon,authenticated;
grant execute on function public.kaisa_systems_account_transition(uuid,text,text,text,integer), public.kaisa_systems_account_history(uuid),
  kaisa_systems_private.account_transition(uuid,text,text,text,integer), kaisa_systems_private.account_history(uuid)
  to authenticated;

-- Enforce a valid session on requests from lifecycle-managed accounts, even
-- when the access token was issued before the account restriction.
create function kaisa_systems_private.lifecycle_session_allowed()
returns boolean language sql stable security definer set search_path = ''
as $$
  select auth.uid() is null
    or not exists(select 1 from kaisa_systems_private.account_lifecycle h where h.account_id=auth.uid())
    or (
      not exists(select 1 from kaisa_systems_private.account_lifecycle h where h.account_id=auth.uid() and h.new_status='archived')
      and exists(
        select 1 from auth.users u join auth.sessions s on s.user_id=u.id
        where u.id=auth.uid() and s.id::text=auth.jwt()->>'session_id'
          and (s.not_after is null or s.not_after>now())
          and u.deleted_at is null and coalesce(u.banned_until,'-infinity')<=now()
      )
    );
$$;
revoke all on function kaisa_systems_private.lifecycle_session_allowed() from public,anon,authenticated;
grant execute on function kaisa_systems_private.lifecycle_session_allowed() to authenticated;
create function public.kaisa_systems_lifecycle_pre_request()
returns void language plpgsql security invoker set search_path = ''
as $$
begin
  if current_user='authenticated' and not kaisa_systems_private.lifecycle_session_allowed() then
    raise exception 'Account session is no longer authorized' using errcode='42501';
  end if;
end;
$$;
revoke all on function public.kaisa_systems_lifecycle_pre_request() from public,anon,authenticated;
grant execute on function public.kaisa_systems_lifecycle_pre_request() to anon,authenticated,service_role;
do $guard$
begin
  if exists(select 1 from pg_roles r, unnest(r.rolconfig) c where r.rolname='authenticator' and c like 'pgrst.db_pre_request=%') then
    raise exception 'An existing PostgREST hook must be composed with the lifecycle guard';
  end if;
end;
$guard$;
alter role authenticator set pgrst.db_pre_request = 'public.kaisa_systems_lifecycle_pre_request';
create policy kaisa_lifecycle_storage_session on storage.objects
  as restrictive for all to authenticated
  using (kaisa_systems_private.lifecycle_session_allowed())
  with check (kaisa_systems_private.lifecycle_session_allowed());

-- Postgres Changes does not run the PostgREST pre-request hook. Apply the
-- same check alongside the existing policies on RLS-enabled published tables.
do $realtime$
declare relation record;
begin
  for relation in
    select t.schemaname, t.tablename from pg_publication_tables t
    join pg_namespace n on n.nspname=t.schemaname
    join pg_class c on c.relnamespace=n.oid and c.relname=t.tablename
    where t.pubname='supabase_realtime' and t.schemaname='public' and c.relrowsecurity
  loop
    execute format(
      'create policy kaisa_lifecycle_realtime_session on %I.%I as restrictive for select to authenticated using (kaisa_systems_private.lifecycle_session_allowed())',
      relation.schemaname, relation.tablename
    );
  end loop;
end;
$realtime$;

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
      CASE WHEN u.deleted_at IS NOT NULL OR EXISTS (SELECT 1 FROM kaisa_systems_private.account_lifecycle h WHERE h.account_id = u.id AND h.new_status = 'archived') THEN 'archived'
        WHEN u.banned_until > now() THEN 'suspended'
        WHEN u.email_confirmed_at IS NULL AND u.phone_confirmed_at IS NULL THEN 'unconfirmed'
        ELSE 'enabled' END AS status,
      CASE WHEN u.deleted_at IS NULL THEN u.email END AS email,
      true AS management_available,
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
        OR strpos(lower(coalesce(a.email,'')), v_search) > 0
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


CREATE OR REPLACE FUNCTION kaisa_systems_private.security_logs(p_days integer default 30,p_source text default null,p_search text default null,p_limit integer default 25,p_offset integer default 0)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $audit$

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

$audit$;

notify pgrst, 'reload config';
notify pgrst, 'reload schema';
commit;

