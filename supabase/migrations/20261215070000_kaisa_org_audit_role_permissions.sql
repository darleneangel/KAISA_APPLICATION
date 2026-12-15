begin;

alter table public.kaisa_org_audit_events
  add column if not exists actor_user_id uuid,
  add column if not exists actor_permissions text[] not null default '{}',
  add column if not exists actor_permissions_recorded boolean not null default false;

create or replace function kaisa_monitoring_private.write_org_audit(
  p_org uuid,
  p_actor uuid,
  p_action text,
  p_module text,
  p_subject text
) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_name text;
  v_actor_role text;
  v_actor_permissions text[] := array[]::text[];
  v_access_context jsonb;
  v_org_published boolean := false;
  v_user_agent text;
  v_browser text;
  v_device text;
begin
  if p_org is null then return; end if;

  if auth.uid() is not null and p_actor is distinct from auth.uid() then
    raise exception 'Audit actor must match the authenticated user'
      using errcode = '42501';
  end if;
  if auth.uid() is null
    and p_actor is not null
    and coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Audit actor may only be supplied by a trusted service'
      using errcode = '42501';
  end if;

  select nullif(pg_catalog.btrim(r.full_name), '')
  into v_actor_name
  from public.resident_profiles r
  where r.user_id = p_actor;

  select m.role
  into v_actor_role
  from public.kaisa_organization_memberships m
  where m.organization_id = p_org
    and m.user_id = p_actor
    and m.status = 'approved'
  limit 1;

  select exists (
    select 1
    from public.kaisa_organizations o
    where o.id = p_org
      and o.status = 'published'
  )
  into v_org_published;

  if v_actor_role in ('Admin', 'Officer') and v_org_published then
    if p_actor = auth.uid() then
      v_access_context := public.kaisa_org_staff_access_context(p_org);
      v_actor_role := v_access_context->>'role';
      if coalesce((v_access_context->>'is_admin')::boolean, false) then
        v_actor_permissions := array['*']::text[];
      else
        select coalesce(
          pg_catalog.array_agg(permission_key order by permission_key),
          array[]::text[]
        )
        into v_actor_permissions
        from pg_catalog.jsonb_array_elements_text(
          v_access_context->'permissions'
        ) as permission(permission_key);
      end if;
    elsif coalesce(auth.role(), '') = 'service_role' then
      if v_actor_role = 'Admin' then
        v_actor_permissions := array['*']::text[];
      else
        select coalesce(
          pg_catalog.array_agg(g.permission_key order by g.permission_key),
          array[]::text[]
        )
        into v_actor_permissions
        from public.kaisa_org_staff_permission_grants g
        where g.organization_id = p_org
          and g.user_id = p_actor;
      end if;
    end if;
  elsif v_actor_role is null and exists (
    select 1
    from auth.users u
    where u.id = p_actor
      and u.raw_app_meta_data->>'kaisa_lgu_role' = 'lgu_verification_admin'
      and u.raw_app_meta_data->>'is_super_admin' = 'true'
  ) then
    v_actor_role := 'Community Affairs';
  end if;

  if p_actor is not null and p_actor = auth.uid() then
    v_user_agent := pg_catalog.lower(coalesce(
      nullif(pg_catalog.current_setting('request.headers', true), '')::jsonb->>'user-agent',
      ''
    ));
    v_browser := case
      when v_user_agent ~ 'edg(a|ios)?/' then 'Edge'
      when v_user_agent ~ '(opr|opera)/' then 'Opera'
      when v_user_agent ~ '(chrome|crios)/' then 'Chrome'
      when v_user_agent ~ '(firefox|fxios)/' then 'Firefox'
      when v_user_agent ~ 'safari/' then 'Safari'
    end;
    v_device := case
      when v_user_agent ~ 'ipad|tablet' then 'Tablet'
      when v_user_agent ~ 'android|iphone|mobile' then 'Mobile'
      when v_user_agent ~ 'windows|macintosh|linux|cros' then 'Desktop'
    end;
  end if;

  insert into public.kaisa_org_audit_events (
    organization_id,
    actor_user_id,
    actor_name,
    actor_role,
    actor_permissions,
    actor_permissions_recorded,
    action,
    module,
    subject,
    browser,
    device
  )
  values (
    p_org,
    p_actor,
    coalesce(
      v_actor_name,
      case when p_actor is null then 'System' else 'Name unavailable' end
    ),
    v_actor_role,
    v_actor_permissions,
    true,
    p_action,
    p_module,
    left(p_subject, 350),
    v_browser,
    v_device
  );
end;
$$;

revoke all on function kaisa_monitoring_private.write_org_audit(
  uuid, uuid, text, text, text
) from public, anon, authenticated, service_role;

create or replace function public.kaisa_org_audit_feed(
  p_organization_id uuid,
  p_query text default '',
  p_actor text default null,
  p_action text default null,
  p_browser text default null,
  p_from date default null,
  p_to date default null,
  p_offset integer default 0,
  p_limit integer default 8,
  p_through_id bigint default null,
  p_facets boolean default true
) returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_through bigint;
  v_result jsonb;
begin
  if not (
    public.kaisa_admin_is_allowed(p_organization_id)
    and public.kaisa_is_tier2((select auth.uid()))
  ) then
    raise exception 'Organization administrator access required'
      using errcode = '42501';
  end if;
  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit not between 1 and 200
    or length(coalesce(p_query, '')) > 160
    or p_from > p_to
    or p_through_id < 0 then
    raise exception 'Invalid audit filter' using errcode = '22023';
  end if;

  select coalesce(p_through_id, max(e.id), 0)
  into v_through
  from public.kaisa_org_audit_events e
  where e.organization_id = p_organization_id;

  with filtered as (
    select e.id,
      e.created_at,
      e.actor_user_id,
      e.actor_name,
      e.actor_role,
      e.actor_permissions,
      e.actor_permissions_recorded,
      e.action,
      e.module,
      e.subject,
      e.browser,
      e.device
    from public.kaisa_org_audit_events e
    where e.organization_id = p_organization_id
      and e.id <= v_through
      and (p_actor is null or e.actor_name = p_actor)
      and (p_action is null or e.action = p_action)
      and (p_browser is null or coalesce(e.browser, 'Not recorded') = p_browser)
      and (
        p_from is null
        or e.created_at >= (p_from::timestamp at time zone 'Asia/Manila')
      )
      and (
        p_to is null
        or e.created_at < ((p_to + 1)::timestamp at time zone 'Asia/Manila')
      )
      and not exists (
        select 1
        from pg_catalog.regexp_split_to_table(
          lower(btrim(coalesce(p_query, ''))),
          '\s+'
        ) t(term)
        where strpos(
          lower(concat_ws(
            ' ',
            e.actor_user_id::text,
            e.actor_name,
            e.actor_role,
            array_to_string(e.actor_permissions, ' '),
            e.action,
            e.module,
            e.subject,
            e.browser,
            e.device
          )),
          t.term
        ) = 0
      )
  ),
  page as (
    select *
    from filtered
    order by created_at desc, id desc
    limit p_limit offset p_offset
  )
  select jsonb_build_object(
    'rows', (
      select coalesce(
        jsonb_agg(to_jsonb(page) order by created_at desc, id desc),
        '[]'::jsonb
      )
      from page
    ),
    'total', (select count(*) from filtered),
    'through_id', v_through
  )
  into v_result;

  if p_facets then
    v_result := v_result || (
      select jsonb_build_object(
        'actors', coalesce(
          jsonb_agg(distinct e.actor_name order by e.actor_name),
          '[]'::jsonb
        ),
        'actions', coalesce(
          jsonb_agg(distinct e.action order by e.action),
          '[]'::jsonb
        ),
        'browsers', coalesce(
          jsonb_agg(
            distinct coalesce(e.browser, 'Not recorded')
            order by coalesce(e.browser, 'Not recorded')
          ),
          '[]'::jsonb
        )
      )
      from public.kaisa_org_audit_events e
      where e.organization_id = p_organization_id
        and e.id <= v_through
    );
  end if;
  return v_result;
end;
$$;

notify pgrst, 'reload schema';

commit;
