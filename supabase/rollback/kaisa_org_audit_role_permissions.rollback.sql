begin;

-- Captured from the deployed database before the proposed migration.
-- The added audit columns intentionally remain in place on rollback.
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
  v_user_agent text;
  v_browser text;
  v_device text;
begin
  if p_org is null then return; end if;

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

  if v_actor_role is null and exists (
    select 1
    from auth.users u
    where u.id = p_actor
      and u.raw_app_meta_data->>'kaisa_lgu_role' = 'lgu_verification_admin'
      and u.raw_app_meta_data->>'is_super_admin' = 'true'
  ) then
    v_actor_role := 'Community Affairs';
  end if;

  if p_actor is not null and p_actor = (select auth.uid()) then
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
    actor_name,
    actor_role,
    action,
    module,
    subject,
    browser,
    device
  )
  values (
    p_org,
    coalesce(
      v_actor_name,
      case when p_actor is null then 'System' else 'Name unavailable' end
    ),
    v_actor_role,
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
  p_query text default ''::text,
  p_actor text default null::text,
  p_action text default null::text,
  p_browser text default null::text,
  p_from date default null::date,
  p_to date default null::date,
  p_offset integer default 0,
  p_limit integer default 8,
  p_through_id bigint default null::bigint,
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
      e.actor_name,
      e.actor_role,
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
          '\\s+'
        ) t(term)
        where strpos(
          lower(concat_ws(
            ' ',
            e.actor_name,
            e.actor_role,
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
