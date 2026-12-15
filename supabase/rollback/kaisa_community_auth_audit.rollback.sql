begin;

-- Rollback procedure for 20261215153000_kaisa_community_auth_audit.sql.
-- Restores the exact pre-change kaisa_monitoring_private.community_audit_feed definition
-- and removes the newly added auth-audit table and logging functions without touching
-- any pre-existing audit tables or records.

create or replace function kaisa_monitoring_private.community_audit_feed(
  p_offset integer,
  p_module text,
  p_query text,
  p_days integer
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare result jsonb;
begin
  perform kaisa_monitoring_private.require_community_assignments();
  if p_offset is null or p_offset < 0 or p_module is null or p_module not in ('All', 'Organization Registry', 'Admin Assignments') or p_days is null or p_days not in (0, 7, 30, 90) or length(coalesce(p_query, '')) > 200 then
    raise exception 'Invalid audit filter' using errcode = '22023';
  end if;
  with events as (
    select h.id, h.created_at, 'Organization Registry'::text as category, h.action, h.organization_name as subject, h.organization_id::text as reference, h.performed_by,
      case when h.action = 'Edited' then 'Changed fields: ' || array_to_string(h.changed_fields, ', ') else 'Organization record created' end as details,
      null::text as previous_value, null::text as new_value, null::text as affected_user
    from kaisa_monitoring_private.organization_record_audit h
    union all
    select h.id, h.created_at, 'Organization Registry',
      case when h.new_status = 'published' and h.previous_status = 'unpublished' then 'Republished'
           when h.new_status = 'published' then 'Published'
           when h.new_status = 'unpublished' then 'Unpublished'
           when h.new_status = 'archived' then 'Archived'
           else 'Status changed' end,
      coalesce(o.name, h.organization_id::text), h.organization_id::text, h.performed_by, h.reason, h.previous_status, h.new_status, null::text
    from kaisa_monitoring_private.organization_status_history h
    left join public.kaisa_organizations o on o.id = h.organization_id
    union all
    select h.id, h.created_at, 'Admin Assignments', h.action, coalesce(o.name, h.organization_id::text), h.organization_id::text, h.performed_by,
      concat_ws(' | ', h.reason, case when nullif(h.authorization_reference, '') is not null then 'Authorization reference: ' || h.authorization_reference end),
      h.previous_role, h.new_role, coalesce(r.full_name, h.user_id::text)
    from kaisa_monitoring_private.admin_assignment_history h
    left join public.kaisa_organizations o on o.id = h.organization_id
    left join public.resident_profiles r on r.user_id = h.user_id
  ), labeled as (
    select e.*, coalesce(u.email, e.performed_by::text, 'Unknown actor') as actor
    from events e
    left join auth.users u on u.id = e.performed_by
  ), filtered as (
    select * from labeled
    where (p_module = 'All' or category = p_module)
      and (p_days = 0 or created_at >= now() - make_interval(days => p_days))
      and (coalesce(p_query, '') = '' or strpos(lower(concat_ws(' ', action, subject, reference, details, actor, affected_user, performed_by::text)), lower(p_query)) > 0)
  ), page as (
    select * from filtered order by created_at desc, category, id desc limit 50 offset p_offset
  )
  select jsonb_build_object(
    'total', (select count(*) from filtered),
    'registry', (select count(*) from filtered where category = 'Organization Registry'),
    'assignments', (select count(*) from filtered where category = 'Admin Assignments'),
    'rows', coalesce((select jsonb_agg(to_jsonb(page) order by created_at desc, category, id desc) from page), '[]'::jsonb)
  ) into result;
  return result;
end;
$function$;

drop function if exists public.kaisa_community_log_auth_event(text, text, uuid);
drop function if exists kaisa_monitoring_private.log_community_auth_event(text, text, uuid);

do $$
begin
  if exists (
    select 1
    from pg_publication_tables p
    where p.pubname = 'supabase_realtime'
      and p.schemaname = 'public'
      and p.tablename = 'kaisa_community_auth_audit'
  ) then
    alter publication supabase_realtime drop table public.kaisa_community_auth_audit;
  end if;
end;
$$;

drop table if exists public.kaisa_community_auth_audit;

notify pgrst, 'reload schema';

commit;
