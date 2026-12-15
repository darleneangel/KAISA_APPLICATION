begin;

-- The latest revision is the account preference state. A write and its audit
-- entry are the same insert, so retries that change nothing add no records.
create table kaisa_monitoring_private.operations_settings_history (
  revision bigint generated always as identity primary key,
  id uuid not null default gen_random_uuid() unique,
  performed_by uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  previous_values jsonb not null,
  updated_values jsonb not null
);
create index operations_settings_history_account_revision
  on kaisa_monitoring_private.operations_settings_history (performed_by, revision desc);
alter table kaisa_monitoring_private.operations_settings_history enable row level security;
revoke all on kaisa_monitoring_private.operations_settings_history from public, anon, authenticated;

create function kaisa_monitoring_private.operations_settings(
  p_general boolean, p_events boolean, p_assignments boolean
) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  account uuid := auth.uid();
  old_values jsonb;
  new_values jsonb;
  writing boolean := p_general is not null or p_events is not null or p_assignments is not null;
begin
  perform kaisa_monitoring_private.require_operations_moderation();
  if writing then
    perform pg_advisory_xact_lock(hashtextextended('kaisa.operations.settings:' || account::text, 0));
  end if;
  select h.updated_values into old_values
  from kaisa_monitoring_private.operations_settings_history h
  where h.performed_by = account order by h.revision desc limit 1;
  old_values := coalesce(old_values, '{"general":true,"events":true,"assignments":true}'::jsonb);
  if not writing then return old_values; end if;
  new_values := jsonb_build_object(
    'general', coalesce(p_general, (old_values->>'general')::boolean),
    'events', coalesce(p_events, (old_values->>'events')::boolean),
    'assignments', coalesce(p_assignments, (old_values->>'assignments')::boolean)
  );
  if new_values is distinct from old_values then
    insert into kaisa_monitoring_private.operations_settings_history
      (performed_by, previous_values, updated_values)
    values (account, old_values, new_values);
  end if;
  return new_values;
end;
$$;
revoke all on function kaisa_monitoring_private.operations_settings(boolean,boolean,boolean) from public, anon, authenticated;
grant execute on function kaisa_monitoring_private.operations_settings(boolean,boolean,boolean) to authenticated;

create function public.kaisa_operations_settings(
  p_general boolean default null, p_events boolean default null, p_assignments boolean default null
) returns jsonb language sql security invoker set search_path = ''
as $$ select kaisa_monitoring_private.operations_settings(p_general,p_events,p_assignments) $$;
revoke all on function public.kaisa_operations_settings(boolean,boolean,boolean) from public, anon, authenticated;
grant execute on function public.kaisa_operations_settings(boolean,boolean,boolean) to authenticated;

create function kaisa_monitoring_private.operations_settings_audit()
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare
  result jsonb;
begin
  perform kaisa_monitoring_private.require_operations_moderation();
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', h.id, 'created_at', h.created_at, 'module', 'Settings', 'action', 'updated',
    'subject', 'Operational notification preferences',
    'description', 'Saved operational notification preferences.',
    'administrator_name', nullif(btrim(u.raw_user_meta_data->>'full_name'), ''),
    'administrator_email', u.email,
    'previous_values', h.previous_values, 'updated_values', h.updated_values
  ) order by h.revision desc), '[]'::jsonb) into result
  from kaisa_monitoring_private.operations_settings_history h
  left join auth.users u on u.id = h.performed_by;
  return result;
end;
$$;
revoke all on function kaisa_monitoring_private.operations_settings_audit() from public, anon, authenticated;
grant execute on function kaisa_monitoring_private.operations_settings_audit() to authenticated;

create or replace function public.kaisa_operations_audit_feed()
returns jsonb language sql stable security invoker set search_path = ''
as $$
  select kaisa_monitoring_private.operations_audit_feed()
      || kaisa_monitoring_private.operations_settings_audit();
$$;
revoke all on function public.kaisa_operations_audit_feed() from public, anon, authenticated;
grant execute on function public.kaisa_operations_audit_feed() to authenticated;

commit;
