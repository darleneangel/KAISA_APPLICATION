begin;

-- Use the same server-owned Systems role and active session as the deployed
-- incident RPCs. Display names are descriptive; user UUIDs remain authoritative.
create function kaisa_systems_private.incident_actor_name(p_id uuid)
returns text language sql stable set search_path=''
as $$
  select coalesce(nullif(btrim(r.full_name),''), nullif(btrim(u.raw_user_meta_data->>'full_name'),''))
  from auth.users u
  left join public.resident_profiles r on r.user_id = u.id
  where u.id = p_id;
$$;

create function kaisa_systems_private.incident_list_filtered(
  p_status text, p_search text, p_limit integer, p_offset integer,
  p_category text, p_severity text, p_days integer
) returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare
  v_search text := lower(btrim(coalesce(p_search,'')));
  v_result jsonb;
begin
  perform kaisa_systems_private.require_incident_admin();
  if (p_status is not null and p_status not in ('open','investigating','resolved','dismissed'))
     or (p_category is not null and p_category not in ('account_access','permissions','data_privacy','suspicious_activity','other'))
     or (p_severity is not null and p_severity not in ('low','medium','high','critical'))
     or (p_days is not null and p_days not in (7,30,90))
     or length(v_search)>120 or p_limit is null or p_limit not between 1 and 50
     or p_offset is null or p_offset<0 then
    raise exception 'Invalid incident filters' using errcode='22023';
  end if;
  with filtered as (
    select i.* from kaisa_systems_private.security_incidents i
    where (p_status is null or i.status=p_status)
      and (p_category is null or i.category=p_category)
      and (p_severity is null or i.severity=p_severity)
      and (p_days is null or i.created_at>=now()-make_interval(days=>p_days))
      and (v_search='' or strpos(lower(i.title),v_search)>0 or strpos(i.id::text,v_search)>0)
  ), page as (
    select * from filtered order by updated_at desc,id limit p_limit offset p_offset
  )
  select jsonb_build_object(
    'advanced_filters', true,
    'summary', (select jsonb_build_object(
      'open',count(*) filter(where status='open'),
      'investigating',count(*) filter(where status='investigating'),
      'resolved',count(*) filter(where status='resolved'),
      'dismissed',count(*) filter(where status='dismissed'),
      'critical_active',count(*) filter(where severity='critical' and status in ('open','investigating'))
    ) from kaisa_systems_private.security_incidents),
    'total',(select count(*) from filtered),
    'rows',coalesce((select jsonb_agg(to_jsonb(p)||jsonb_build_object(
      'reported_by_name',kaisa_systems_private.incident_actor_name(p.created_by)
    ) order by p.updated_at desc,p.id) from page p),'[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$$;

create or replace function kaisa_systems_private.incident_list(
  p_status text default null, p_search text default null,
  p_limit integer default 20, p_offset integer default 0
) returns jsonb language sql stable security invoker set search_path=''
as $$
  select kaisa_systems_private.incident_list_filtered(
    p_status,p_search,p_limit,p_offset,null,null,null);
$$;

create function public.kaisa_systems_incident_list_filtered(
  p_status text, p_search text, p_limit integer, p_offset integer,
  p_category text, p_severity text, p_days integer
) returns jsonb language sql stable security invoker set search_path=''
as $$
  select kaisa_systems_private.incident_list_filtered(
    p_status,p_search,p_limit,p_offset,p_category,p_severity,p_days);
$$;

create or replace function kaisa_systems_private.incident_history(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
begin
  perform kaisa_systems_private.require_incident_admin();
  if p_id is null or not exists (
    select 1 from kaisa_systems_private.security_incidents where id=p_id
  ) then
    raise exception 'Incident not found' using errcode='22023';
  end if;
  return coalesce((select jsonb_agg(to_jsonb(h)||jsonb_build_object(
    'performed_by_name',kaisa_systems_private.incident_actor_name(h.performed_by)
  ) order by h.id desc)
  from kaisa_systems_private.security_incident_history h where h.incident_id=p_id),'[]'::jsonb);
end;
$$;

-- A separate audit source avoids overwriting other security log changes.
-- It reads the immutable incident history instead of duplicating it.
create function kaisa_systems_private.incident_audit(
  p_days integer, p_search text, p_limit integer, p_offset integer
) returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare
  v_search text := lower(btrim(coalesce(p_search,'')));
  v_result jsonb;
begin
  perform kaisa_systems_private.require_incident_admin();
  if p_days is null or p_days not in (7,30,90) or length(v_search)>100
     or p_limit is null or p_limit not between 1 and 50 or p_offset is null or p_offset<0 then
    raise exception 'Invalid incident audit filters' using errcode='22023';
  end if;
  with records as (
    select 'incidents'::text as source, 'incident-'||h.id::text as event_id, h.id as revision, h.created_at,
      case when h.previous_status is null then 'Incident created'
        else 'Incident status changed' end as action,
      h.performed_by as actor_id, kaisa_systems_private.incident_actor_name(h.performed_by) as actor_name,
      h.incident_id as target_id, i.title as subject, h.previous_status, h.new_status, h.reason
    from kaisa_systems_private.security_incident_history h
    join kaisa_systems_private.security_incidents i on i.id=h.incident_id
    where h.created_at>=now()-make_interval(days=>p_days)
  ), filtered as (
    select * from records r
    where v_search='' or strpos(lower(r.action),v_search)>0
      or strpos(lower(r.subject),v_search)>0 or strpos(r.target_id::text,v_search)>0
      or strpos(r.event_id,v_search)>0 or strpos(r.actor_id::text,v_search)>0
      or strpos(lower(coalesce(r.actor_name,'')),v_search)>0
  ), page as (
    select * from filtered order by created_at desc,revision desc limit p_limit offset p_offset
  )
  select jsonb_build_object(
    'summary',jsonb_build_object('total',(select count(*) from records)),
    'total',(select count(*) from filtered),
    'rows',coalesce((select jsonb_agg(to_jsonb(p)-'revision' order by p.created_at desc,p.revision desc) from page p),'[]'::jsonb),
    'as_of',now()
  ) into v_result;
  return v_result;
end;
$$;

create function public.kaisa_systems_incident_audit(
  p_days integer, p_search text, p_limit integer, p_offset integer
) returns jsonb language sql stable security invoker set search_path=''
as $$
  select kaisa_systems_private.incident_audit(p_days,p_search,p_limit,p_offset);
$$;

revoke all on function kaisa_systems_private.incident_actor_name(uuid) from public,anon,authenticated;
revoke all on function kaisa_systems_private.incident_list_filtered(text,text,integer,integer,text,text,integer),
  public.kaisa_systems_incident_list_filtered(text,text,integer,integer,text,text,integer),
  kaisa_systems_private.incident_audit(integer,text,integer,integer),
  public.kaisa_systems_incident_audit(integer,text,integer,integer) from public,anon,authenticated;
grant execute on function kaisa_systems_private.incident_list_filtered(text,text,integer,integer,text,text,integer),
  public.kaisa_systems_incident_list_filtered(text,text,integer,integer,text,text,integer),
  kaisa_systems_private.incident_audit(integer,text,integer,integer),
  public.kaisa_systems_incident_audit(integer,text,integer,integer) to authenticated;

notify pgrst, 'reload schema';
commit;
