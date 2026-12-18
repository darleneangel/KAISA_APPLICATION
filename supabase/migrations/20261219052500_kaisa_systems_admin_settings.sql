begin;

create table if not exists public.kaisa_systems_admin_settings (
  user_id uuid primary key references auth.users(id) on delete cascade,
  full_name text check (
    full_name is null
    or (char_length(btrim(full_name)) between 2 and 80)
  ),
  security_incident_updates boolean not null default true,
  account_access_changes boolean not null default true,
  role_permission_changes boolean not null default true,
  system_health_alerts boolean not null default true,
  password_reset_requested_at timestamptz,
  updated_at timestamptz not null default now()
);

alter table public.kaisa_systems_admin_settings enable row level security;
revoke all on public.kaisa_systems_admin_settings from public, anon, authenticated;
grant select, insert, update on public.kaisa_systems_admin_settings to authenticated;

create or replace function kaisa_systems_private.is_systems_admin()
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return (select auth.uid()) is not null
    and exists (
      select 1
      from auth.users u
      join auth.sessions s on s.user_id = u.id
      where u.id = (select auth.uid())
        and s.id::text = auth.jwt()->>'session_id'
        and (s.not_after is null or s.not_after > now())
        and u.deleted_at is null
        and (u.banned_until is null or u.banned_until <= now())
        and u.raw_app_meta_data->'is_super_admin' = 'true'::jsonb
        and u.raw_app_meta_data->>'kaisa_lgu_role' = 'lgu_it_admin'
    );
end;
$$;

revoke all on function kaisa_systems_private.is_systems_admin() from public, anon;
grant execute on function kaisa_systems_private.is_systems_admin() to authenticated;

drop policy if exists kaisa_systems_settings_select on public.kaisa_systems_admin_settings;
create policy kaisa_systems_settings_select
  on public.kaisa_systems_admin_settings
  for select to authenticated
  using (
    user_id = (select auth.uid())
    and kaisa_systems_private.is_systems_admin()
  );

drop policy if exists kaisa_systems_settings_insert on public.kaisa_systems_admin_settings;
create policy kaisa_systems_settings_insert
  on public.kaisa_systems_admin_settings
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and kaisa_systems_private.is_systems_admin()
  );

drop policy if exists kaisa_systems_settings_update on public.kaisa_systems_admin_settings;
create policy kaisa_systems_settings_update
  on public.kaisa_systems_admin_settings
  for update to authenticated
  using (
    user_id = (select auth.uid())
    and kaisa_systems_private.is_systems_admin()
  )
  with check (
    user_id = (select auth.uid())
    and kaisa_systems_private.is_systems_admin()
  );

create or replace function kaisa_systems_private.touch_systems_admin_settings()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists kaisa_touch_systems_admin_settings on public.kaisa_systems_admin_settings;
create trigger kaisa_touch_systems_admin_settings
  before insert or update on public.kaisa_systems_admin_settings
  for each row
  execute function kaisa_systems_private.touch_systems_admin_settings();

do $$
begin
  if not exists (
    select 1
    from pg_publication_tables p
    where p.pubname = 'supabase_realtime'
      and p.schemaname = 'public'
      and p.tablename = 'kaisa_systems_admin_settings'
  ) then
    alter publication supabase_realtime add table public.kaisa_systems_admin_settings;
  end if;
end;
$$;

create or replace function kaisa_systems_private.systems_settings_overview()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_user record;
  v_settings public.kaisa_systems_admin_settings%rowtype;
  v_full_name text;
begin
  if not kaisa_systems_private.is_systems_admin() then
    raise exception 'Systems administrator access required' using errcode = '42501';
  end if;

  insert into public.kaisa_systems_admin_settings (user_id, full_name)
  select
    u.id,
    case
      when char_length(btrim(coalesce(
        u.raw_user_meta_data->>'full_name',
        u.raw_user_meta_data->>'display_name',
        u.raw_user_meta_data->>'name',
        ''
      ))) between 2 and 80
      then btrim(coalesce(
        u.raw_user_meta_data->>'full_name',
        u.raw_user_meta_data->>'display_name',
        u.raw_user_meta_data->>'name'
      ))
      else null
    end
  from auth.users u
  where u.id = v_uid
  on conflict (user_id) do nothing;

  select
    u.id,
    u.email,
    u.created_at,
    u.last_sign_in_at,
    u.email_confirmed_at,
    u.banned_until,
    u.raw_app_meta_data,
    u.raw_user_meta_data
  into v_user
  from auth.users u
  where u.id = v_uid;

  select *
  into v_settings
  from public.kaisa_systems_admin_settings s
  where s.user_id = v_uid;

  v_full_name := coalesce(
    nullif(btrim(v_settings.full_name), ''),
    nullif(btrim(v_user.raw_user_meta_data->>'full_name'), ''),
    nullif(btrim(v_user.raw_user_meta_data->>'display_name'), ''),
    nullif(btrim(v_user.raw_user_meta_data->>'name'), ''),
    'Systems Administrator'
  );

  return jsonb_build_object(
    'user_id', v_user.id,
    'email', v_user.email,
    'full_name', v_full_name,
    'role_code', coalesce(v_user.raw_app_meta_data->>'kaisa_lgu_role', ''),
    'role_label', 'Systems Administrator',
    'role_verified', (
      coalesce(v_user.raw_app_meta_data->>'is_super_admin', 'false') = 'true'
      and v_user.raw_app_meta_data->>'kaisa_lgu_role' = 'lgu_it_admin'
    ),
    'account_status', case
      when v_user.banned_until is not null and v_user.banned_until > now() then 'Restricted'
      when v_user.email_confirmed_at is null then 'Email Unconfirmed'
      else 'Active'
    end,
    'created_at', v_user.created_at,
    'last_sign_in_at', v_user.last_sign_in_at,
    'preferences', jsonb_build_object(
      'security_incident_updates', coalesce(v_settings.security_incident_updates, true),
      'account_access_changes', coalesce(v_settings.account_access_changes, true),
      'role_permission_changes', coalesce(v_settings.role_permission_changes, true),
      'system_health_alerts', coalesce(v_settings.system_health_alerts, true)
    ),
    'password_reset_requested_at', v_settings.password_reset_requested_at,
    'updated_at', v_settings.updated_at
  );
end;
$$;

create or replace function kaisa_systems_private.systems_update_settings(
  p_full_name text default null,
  p_security_incident_updates boolean default null,
  p_account_access_changes boolean default null,
  p_role_permission_changes boolean default null,
  p_system_health_alerts boolean default null,
  p_restore_defaults boolean default false,
  p_mark_password_reset boolean default false
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_name text := case
    when p_full_name is null then null
    else btrim(p_full_name)
  end;
  v_prev public.kaisa_systems_admin_settings%rowtype;
begin
  if not kaisa_systems_private.is_systems_admin() then
    raise exception 'Systems administrator access required' using errcode = '42501';
  end if;

  if p_full_name is not null and (char_length(v_name) < 2 or char_length(v_name) > 80) then
    raise exception 'Full name must be between 2 and 80 characters.' using errcode = '22023';
  end if;

  select * into v_prev
  from public.kaisa_systems_admin_settings s
  where s.user_id = v_uid;

  insert into public.kaisa_systems_admin_settings (
    user_id,
    full_name,
    security_incident_updates,
    account_access_changes,
    role_permission_changes,
    system_health_alerts,
    password_reset_requested_at
  )
  values (
    v_uid,
    v_name,
    case when p_restore_defaults then true else coalesce(p_security_incident_updates, true) end,
    case when p_restore_defaults then true else coalesce(p_account_access_changes, true) end,
    case when p_restore_defaults then true else coalesce(p_role_permission_changes, true) end,
    case when p_restore_defaults then true else coalesce(p_system_health_alerts, true) end,
    case when p_mark_password_reset then now() else null end
  )
  on conflict (user_id) do update
  set
    full_name = case
      when p_full_name is not null then v_name
      else public.kaisa_systems_admin_settings.full_name
    end,
    security_incident_updates = case
      when p_restore_defaults then true
      when p_security_incident_updates is not null then p_security_incident_updates
      else public.kaisa_systems_admin_settings.security_incident_updates
    end,
    account_access_changes = case
      when p_restore_defaults then true
      when p_account_access_changes is not null then p_account_access_changes
      else public.kaisa_systems_admin_settings.account_access_changes
    end,
    role_permission_changes = case
      when p_restore_defaults then true
      when p_role_permission_changes is not null then p_role_permission_changes
      else public.kaisa_systems_admin_settings.role_permission_changes
    end,
    system_health_alerts = case
      when p_restore_defaults then true
      when p_system_health_alerts is not null then p_system_health_alerts
      else public.kaisa_systems_admin_settings.system_health_alerts
    end,
    password_reset_requested_at = case
      when p_mark_password_reset then now()
      else public.kaisa_systems_admin_settings.password_reset_requested_at
    end;

  if to_regprocedure('kaisa_systems_private.log_systems_audit_event(text,text,text,text,text,text,text,uuid)') is not null then
    if p_full_name is not null and v_name is distinct from v_prev.full_name then
      perform kaisa_systems_private.log_systems_audit_event(
        'settings',
        'Administrative Settings Changes',
        'Administrator Profile',
        'Updated Systems Administrator display name.',
        null,
        v_prev.full_name,
        v_name,
        null
      );
    elsif p_restore_defaults then
      perform kaisa_systems_private.log_systems_audit_event(
        'settings',
        'Administrative Settings Changes',
        'Notification Preferences',
        'Restored default Systems notification preferences.',
        null,
        null,
        'all_enabled',
        null
      );
    elsif p_mark_password_reset then
      perform kaisa_systems_private.log_systems_audit_event(
        'settings',
        'Administrative Settings Changes',
        'Password Recovery',
        'Requested password recovery email for Systems Administrator account.',
        null,
        null,
        null,
        null
      );
    elsif p_security_incident_updates is not null
       or p_account_access_changes is not null
       or p_role_permission_changes is not null
       or p_system_health_alerts is not null then
      perform kaisa_systems_private.log_systems_audit_event(
        'settings',
        'Administrative Settings Changes',
        'Notification Preferences',
        'Updated Systems notification preferences.',
        null,
        null,
        null,
        null
      );
    end if;
  end if;

  return kaisa_systems_private.systems_settings_overview();
end;
$$;

revoke all on function kaisa_systems_private.systems_settings_overview() from public, anon, authenticated;
revoke all on function kaisa_systems_private.systems_update_settings(text, boolean, boolean, boolean, boolean, boolean, boolean) from public, anon, authenticated;
grant execute on function kaisa_systems_private.systems_settings_overview() to authenticated;
grant execute on function kaisa_systems_private.systems_update_settings(text, boolean, boolean, boolean, boolean, boolean, boolean) to authenticated;

create or replace function public.kaisa_systems_settings_overview()
returns jsonb
language sql
volatile
set search_path = ''
as $$
  select kaisa_systems_private.systems_settings_overview();
$$;

create or replace function public.kaisa_systems_update_settings(
  p_full_name text default null,
  p_security_incident_updates boolean default null,
  p_account_access_changes boolean default null,
  p_role_permission_changes boolean default null,
  p_system_health_alerts boolean default null,
  p_restore_defaults boolean default false,
  p_mark_password_reset boolean default false
)
returns jsonb
language sql
volatile
set search_path = ''
as $$
  select kaisa_systems_private.systems_update_settings(
    p_full_name,
    p_security_incident_updates,
    p_account_access_changes,
    p_role_permission_changes,
    p_system_health_alerts,
    p_restore_defaults,
    p_mark_password_reset
  );
$$;

revoke all on function public.kaisa_systems_settings_overview() from public, anon, authenticated;
revoke all on function public.kaisa_systems_update_settings(text, boolean, boolean, boolean, boolean, boolean, boolean) from public, anon, authenticated;
grant execute on function public.kaisa_systems_settings_overview() to authenticated;
grant execute on function public.kaisa_systems_update_settings(text, boolean, boolean, boolean, boolean, boolean, boolean) to authenticated;

notify pgrst, 'reload schema';

commit;
