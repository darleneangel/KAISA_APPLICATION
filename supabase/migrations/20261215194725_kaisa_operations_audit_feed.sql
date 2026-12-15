begin;

-- Consolidate existing ledgers without copying, creating, or modifying events.
-- The Operations guard reads trusted auth metadata on every call.
create or replace function kaisa_monitoring_private.operations_audit_feed()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  result jsonb;
begin
  perform kaisa_monitoring_private.require_operations_moderation();

  with audit_rows as (
    select h.id, h.created_at, h.performed_by,
      'Official Announcements'::text as module,
      h.action::text as action,
      coalesce(h.new_data->>'title', a.title) as subject,
      h.announcement_id::text as reference,
      h.reason as description,
      jsonb_strip_nulls(jsonb_build_object(
        'title', h.previous_data->'title',
        'category', h.previous_data->'category',
        'priority', h.previous_data->'priority',
        'status', h.previous_status,
        'version', h.previous_data->'version'
      )) as previous_values,
      jsonb_strip_nulls(jsonb_build_object(
        'title', h.new_data->'title',
        'category', h.new_data->'category',
        'priority', h.new_data->'priority',
        'status', h.new_status,
        'version', h.new_data->'version'
      )) as updated_values
    from kaisa_monitoring_private.lgu_announcement_history h
    join kaisa_monitoring_private.lgu_announcements a on a.id = h.announcement_id

    union all

    select h.id, h.created_at, h.performed_by, 'Event Management',
      case h.new_status
        when 'investigating' then 'Review started'
        when 'resolved' then 'Report resolved'
        when 'dismissed' then 'Report dismissed'
        else 'Review status changed'
      end,
      e.title, h.report_id::text, h.reason,
      jsonb_build_object('status', h.previous_status),
      jsonb_build_object('status', h.new_status)
    from kaisa_monitoring_private.event_moderation_history h
    join public.kaisa_event_private_reports r on r.id = h.report_id
    left join public.kaisa_events e on e.id = r.event_id

    union all

    -- Auth audit persistence is configured separately. Only expose persisted
    -- login/logout records for accounts currently assigned to Operations.
    -- Never return the Auth payload, metadata, session data, or IP address.
    select h.id, h.created_at, u.id, 'Authentication',
      case h.payload->>'action' when 'login' then 'Login' else 'Logout' end,
      'Operations administrator account', null::text, null::text,
      null::jsonb, null::jsonb
    from auth.audit_log_entries h
    join auth.users u on u.id::text = h.payload->>'actor_id'
    where h.payload->>'action' in ('login', 'logout')
      and u.raw_app_meta_data->>'kaisa_lgu_role' = 'lgu_operations_admin'
      and u.raw_app_meta_data->'is_super_admin' = 'true'::jsonb
      and u.deleted_at is null
  ), projected as (
    select a.*, nullif(btrim(u.raw_user_meta_data->>'full_name'), '') as administrator_name,
      nullif(btrim(u.email), '') as administrator_email
    from audit_rows a
    left join auth.users u on u.id = a.performed_by
  )
  select coalesce(jsonb_agg(
    to_jsonb(p) - 'performed_by' order by p.created_at desc, p.id desc
  ), '[]'::jsonb)
  into result
  from projected p;

  return result;
end;
$$;

revoke all on function kaisa_monitoring_private.operations_audit_feed() from public, anon, authenticated;
grant execute on function kaisa_monitoring_private.operations_audit_feed() to authenticated;

create or replace function public.kaisa_operations_audit_feed()
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  select kaisa_monitoring_private.operations_audit_feed();
$$;

revoke all on function public.kaisa_operations_audit_feed() from public, anon, authenticated;
grant execute on function public.kaisa_operations_audit_feed() to authenticated;

commit;
