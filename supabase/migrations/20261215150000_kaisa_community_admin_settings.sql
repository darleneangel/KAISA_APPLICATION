begin;

create table if not exists public.kaisa_community_admin_settings (
  user_id uuid primary key references auth.users(id) on delete cascade,
  display_name text check (
    display_name is null
    or (char_length(btrim(display_name)) between 2 and 80)
  ),
  new_application_alerts boolean not null default true,
  manual_review_referrals boolean not null default true,
  resubmission_updates boolean not null default true,
  password_reset_requested_at timestamptz,
  updated_at timestamptz not null default now()
);

alter table public.kaisa_community_admin_settings enable row level security;
revoke all on public.kaisa_community_admin_settings from public, anon, authenticated;
grant select, insert, update on public.kaisa_community_admin_settings to authenticated;

create or replace function kaisa_monitoring_private.is_community_admin()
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
      where u.id = (select auth.uid())
        and u.raw_app_meta_data->>'kaisa_lgu_role' = 'lgu_verification_admin'
        and u.raw_app_meta_data->>'is_super_admin' = 'true'
        and (u.banned_until is null or u.banned_until <= now())
        and u.deleted_at is null
    );
end;
$$;

revoke all on function kaisa_monitoring_private.is_community_admin() from public, anon;
grant execute on function kaisa_monitoring_private.is_community_admin() to authenticated;

drop policy if exists kaisa_community_settings_select on public.kaisa_community_admin_settings;
create policy kaisa_community_settings_select
  on public.kaisa_community_admin_settings
  for select to authenticated
  using (
    user_id = (select auth.uid())
    and kaisa_monitoring_private.is_community_admin()
  );

drop policy if exists kaisa_community_settings_insert on public.kaisa_community_admin_settings;
create policy kaisa_community_settings_insert
  on public.kaisa_community_admin_settings
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and kaisa_monitoring_private.is_community_admin()
  );

drop policy if exists kaisa_community_settings_update on public.kaisa_community_admin_settings;
create policy kaisa_community_settings_update
  on public.kaisa_community_admin_settings
  for update to authenticated
  using (
    user_id = (select auth.uid())
    and kaisa_monitoring_private.is_community_admin()
  )
  with check (
    user_id = (select auth.uid())
    and kaisa_monitoring_private.is_community_admin()
  );

create or replace function kaisa_monitoring_private.touch_community_admin_settings()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists kaisa_touch_community_admin_settings on public.kaisa_community_admin_settings;
create trigger kaisa_touch_community_admin_settings
  before insert or update on public.kaisa_community_admin_settings
  for each row
  execute function kaisa_monitoring_private.touch_community_admin_settings();

do $$
begin
  if not exists (
    select 1
    from pg_publication_tables p
    where p.pubname = 'supabase_realtime'
      and p.schemaname = 'public'
      and p.tablename = 'kaisa_community_admin_settings'
  ) then
    alter publication supabase_realtime add table public.kaisa_community_admin_settings;
  end if;
end;
$$;

insert into public.kaisa_community_admin_settings (user_id, display_name)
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
where u.deleted_at is null
  and u.raw_app_meta_data->>'is_super_admin' = 'true'
  and u.raw_app_meta_data->>'kaisa_lgu_role' = 'lgu_verification_admin'
on conflict (user_id) do nothing;

create or replace function kaisa_monitoring_private.community_settings_overview()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_user record;
  v_settings public.kaisa_community_admin_settings%rowtype;
  v_mfa_factors jsonb;
  v_mfa_enabled boolean;
  v_sessions jsonb;
  v_session_count integer;
  v_display_name text;
begin
  perform kaisa_monitoring_private.require_community_assignments();

  insert into public.kaisa_community_admin_settings (user_id, display_name)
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
  from public.kaisa_community_admin_settings s
  where s.user_id = v_uid;

  v_display_name := coalesce(
    nullif(btrim(v_settings.display_name), ''),
    nullif(btrim(v_user.raw_user_meta_data->>'full_name'), ''),
    nullif(btrim(v_user.raw_user_meta_data->>'display_name'), ''),
    nullif(btrim(v_user.raw_user_meta_data->>'name'), ''),
    'Verification Admin'
  );

  select
    exists(
      select 1
      from auth.mfa_factors f
      where f.user_id = v_uid
        and f.status = 'verified'
    ),
    coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'id', f.id,
            'friendly_name', f.friendly_name,
            'factor_type', f.factor_type::text,
            'status', f.status::text,
            'created_at', f.created_at
          )
          order by f.created_at desc
        )
        from auth.mfa_factors f
        where f.user_id = v_uid
          and f.status = 'verified'
      ),
      '[]'::jsonb
    )
  into v_mfa_enabled, v_mfa_factors;

  select
    count(*)::integer,
    coalesce(
      (
        select jsonb_agg(to_jsonb(sess) order by sess.updated_at desc)
        from (
          select
            s.id,
            s.created_at,
            s.updated_at,
            s.aal::text as aal,
            s.user_agent,
            host(s.ip) as ip
          from auth.sessions s
          where s.user_id = v_uid
            and (s.not_after is null or s.not_after > now())
          order by s.updated_at desc
          limit 10
        ) sess
      ),
      '[]'::jsonb
    )
  into v_session_count, v_sessions
  from auth.sessions s
  where s.user_id = v_uid
    and (s.not_after is null or s.not_after > now());

  return jsonb_build_object(
    'user_id', v_user.id,
    'email', v_user.email,
    'display_name', v_display_name,
    'role_code', coalesce(v_user.raw_app_meta_data->>'kaisa_lgu_role', ''),
    'role_label', 'Verification Administrator',
    'role_verified', (
      coalesce(v_user.raw_app_meta_data->>'is_super_admin', 'false') = 'true'
      and v_user.raw_app_meta_data->>'kaisa_lgu_role' = 'lgu_verification_admin'
    ),
    'created_at', v_user.created_at,
    'last_sign_in_at', v_user.last_sign_in_at,
    'email_confirmed', v_user.email_confirmed_at is not null,
    'account_status', case
      when v_user.banned_until is not null and v_user.banned_until > now() then 'Restricted'
      when v_user.email_confirmed_at is null then 'Email Unconfirmed'
      else 'Active'
    end,
    'mfa_enabled', v_mfa_enabled,
    'mfa_factors', v_mfa_factors,
    'active_sessions_count', v_session_count,
    'sessions', v_sessions,
    'preferences', jsonb_build_object(
      'new_application_alerts', coalesce(v_settings.new_application_alerts, true),
      'manual_review_referrals', coalesce(v_settings.manual_review_referrals, true),
      'resubmission_updates', coalesce(v_settings.resubmission_updates, true)
    ),
    'password_reset_requested_at', v_settings.password_reset_requested_at,
    'updated_at', v_settings.updated_at,
    'server_time', statement_timestamp()
  );
end;
$$;

create or replace function kaisa_monitoring_private.community_update_settings(
  p_display_name text default null,
  p_new_application_alerts boolean default null,
  p_manual_review_referrals boolean default null,
  p_resubmission_updates boolean default null,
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
    when p_display_name is null then null
    else btrim(p_display_name)
  end;
begin
  perform kaisa_monitoring_private.require_community_assignments();

  if p_display_name is not null and (char_length(v_name) < 2 or char_length(v_name) > 80) then
    raise exception 'Display name must be between 2 and 80 characters.' using errcode = '22023';
  end if;

  insert into public.kaisa_community_admin_settings (
    user_id,
    display_name,
    new_application_alerts,
    manual_review_referrals,
    resubmission_updates,
    password_reset_requested_at
  )
  values (
    v_uid,
    v_name,
    case when p_restore_defaults then true else coalesce(p_new_application_alerts, true) end,
    case when p_restore_defaults then true else coalesce(p_manual_review_referrals, true) end,
    case when p_restore_defaults then true else coalesce(p_resubmission_updates, true) end,
    case when p_mark_password_reset then now() else null end
  )
  on conflict (user_id) do update
  set
    display_name = case
      when p_display_name is not null then v_name
      else public.kaisa_community_admin_settings.display_name
    end,
    new_application_alerts = case
      when p_restore_defaults then true
      when p_new_application_alerts is not null then p_new_application_alerts
      else public.kaisa_community_admin_settings.new_application_alerts
    end,
    manual_review_referrals = case
      when p_restore_defaults then true
      when p_manual_review_referrals is not null then p_manual_review_referrals
      else public.kaisa_community_admin_settings.manual_review_referrals
    end,
    resubmission_updates = case
      when p_restore_defaults then true
      when p_resubmission_updates is not null then p_resubmission_updates
      else public.kaisa_community_admin_settings.resubmission_updates
    end,
    password_reset_requested_at = case
      when p_mark_password_reset then now()
      else public.kaisa_community_admin_settings.password_reset_requested_at
    end;

  return kaisa_monitoring_private.community_settings_overview();
end;
$$;

revoke all on function kaisa_monitoring_private.community_settings_overview() from public, anon;
revoke all on function kaisa_monitoring_private.community_update_settings(text, boolean, boolean, boolean, boolean, boolean) from public, anon;
grant execute on function kaisa_monitoring_private.community_settings_overview() to authenticated;
grant execute on function kaisa_monitoring_private.community_update_settings(text, boolean, boolean, boolean, boolean, boolean) to authenticated;

create or replace function public.kaisa_community_settings_overview()
returns jsonb
language sql
volatile
set search_path = ''
as $$
  select kaisa_monitoring_private.community_settings_overview();
$$;

create or replace function public.kaisa_community_update_settings(
  p_display_name text default null,
  p_new_application_alerts boolean default null,
  p_manual_review_referrals boolean default null,
  p_resubmission_updates boolean default null,
  p_restore_defaults boolean default false,
  p_mark_password_reset boolean default false
)
returns jsonb
language sql
volatile
set search_path = ''
as $$
  select kaisa_monitoring_private.community_update_settings(
    p_display_name,
    p_new_application_alerts,
    p_manual_review_referrals,
    p_resubmission_updates,
    p_restore_defaults,
    p_mark_password_reset
  );
$$;

revoke all on function public.kaisa_community_settings_overview() from public, anon;
revoke all on function public.kaisa_community_update_settings(text, boolean, boolean, boolean, boolean, boolean) from public, anon;
grant execute on function public.kaisa_community_settings_overview() to authenticated;
grant execute on function public.kaisa_community_update_settings(text, boolean, boolean, boolean, boolean, boolean) to authenticated;

commit;
