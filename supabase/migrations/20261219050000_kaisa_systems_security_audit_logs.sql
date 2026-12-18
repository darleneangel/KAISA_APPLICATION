begin;

-- Non-destructive extension of Systems Security & Audit Logs.
-- Preserves all historical records in auth.audit_log_entries,
-- public.kaisa_org_staff_audit_logs, and kaisa_systems_private.account_lifecycle.

create table if not exists kaisa_systems_private.systems_audit_events (
  id uuid primary key default gen_random_uuid(),
  source text not null check (source in ('auth', 'roles', 'security', 'settings')),
  action text not null check (char_length(btrim(action)) between 1 and 100),
  actor_id uuid not null references auth.users(id) on delete cascade,
  subject text not null check (char_length(btrim(subject)) between 1 and 200),
  details text not null check (char_length(btrim(details)) between 1 and 400),
  reason text,
  previous_status text,
  new_status text,
  session_id uuid,
  created_at timestamptz not null default now()
);

create unique index if not exists systems_audit_events_session_login_idx
  on kaisa_systems_private.systems_audit_events (session_id, action)
  where session_id is not null and action = 'login';

create unique index if not exists systems_audit_events_session_logout_idx
  on kaisa_systems_private.systems_audit_events (session_id, action)
  where session_id is not null and action in ('logout', 'session_expired');

create index if not exists systems_audit_events_created_idx
  on kaisa_systems_private.systems_audit_events (created_at desc);

alter table kaisa_systems_private.systems_audit_events enable row level security;
revoke all on kaisa_systems_private.systems_audit_events from public, anon, authenticated;

create or replace function kaisa_systems_private.log_systems_audit_event(
  p_source text,
  p_action text,
  p_subject text,
  p_details text,
  p_reason text default null,
  p_previous_status text default null,
  p_new_status text default null,
  p_session_id uuid default null
)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or not exists (
    select 1
    from auth.users u
    join auth.sessions s on s.user_id = u.id
    where u.id = v_uid
      and s.id::text = auth.jwt()->>'session_id'
      and (s.not_after is null or s.not_after > now())
      and u.deleted_at is null
      and (u.banned_until is null or u.banned_until <= now())
      and u.raw_app_meta_data->'is_super_admin' = 'true'::jsonb
      and u.raw_app_meta_data->>'kaisa_lgu_role' = 'lgu_it_admin'
  ) then
    raise exception 'Systems administrator access required' using errcode = '42501';
  end if;

  if p_source is null or p_source not in ('auth', 'roles', 'security', 'settings') then
    raise exception 'Invalid audit source.' using errcode = '22023';
  end if;

  if p_action is null or char_length(btrim(p_action)) not between 1 and 100 then
    raise exception 'Invalid audit action.' using errcode = '22023';
  end if;

  insert into kaisa_systems_private.systems_audit_events (
    source,
    action,
    actor_id,
    subject,
    details,
    reason,
    previous_status,
    new_status,
    session_id
  )
  values (
    p_source,
    btrim(p_action),
    v_uid,
    left(coalesce(nullif(btrim(p_subject), ''), 'Systems Workspace'), 200),
    left(coalesce(nullif(btrim(p_details), ''), btrim(p_action)), 400),
    nullif(left(btrim(coalesce(p_reason, '')), 400), ''),
    nullif(left(btrim(coalesce(p_previous_status, '')), 120), ''),
    nullif(left(btrim(coalesce(p_new_status, '')), 120), ''),
    p_session_id
  )
  on conflict do nothing;
end;
$$;

revoke all on function kaisa_systems_private.log_systems_audit_event(text, text, text, text, text, text, text, uuid)
  from public, anon, authenticated;

create or replace function public.kaisa_systems_log_audit_event(
  p_source text,
  p_action text,
  p_subject text,
  p_details text,
  p_reason text default null
)
returns void
language sql
volatile
set search_path = ''
as $$
  select kaisa_systems_private.log_systems_audit_event(
    p_source,
    p_action,
    p_subject,
    p_details,
    p_reason,
    null,
    null,
    null
  );
$$;

revoke all on function public.kaisa_systems_log_audit_event(text, text, text, text, text)
  from public, anon, authenticated;
grant execute on function public.kaisa_systems_log_audit_event(text, text, text, text, text)
  to authenticated;

create or replace function kaisa_systems_private.security_logs(
  p_days integer default 30,
  p_source text default null,
  p_search text default null,
  p_limit integer default 25,
  p_offset integer default 0,
  p_action text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $audit$
declare
  v_search text := lower(btrim(coalesce(p_search, '')));
  v_action text := lower(btrim(coalesce(p_action, '')));
  v_result jsonb;
begin
  if auth.uid() is null or not exists (
    select 1
    from auth.users u
    join auth.sessions s on s.user_id = u.id
    where u.id = auth.uid()
      and s.id::text = auth.jwt()->>'session_id'
      and (s.not_after is null or s.not_after > now())
      and u.deleted_at is null
      and (u.banned_until is null or u.banned_until <= now())
      and u.raw_app_meta_data->'is_super_admin' = 'true'::jsonb
      and u.raw_app_meta_data->>'kaisa_lgu_role' = 'lgu_it_admin'
  ) then
    raise exception 'Systems administrator access required' using errcode = '42501';
  end if;

  if p_days is null or p_days not in (7, 30, 90)
    or (p_source is not null and p_source not in ('auth', 'staff', 'accounts', 'roles', 'security', 'settings'))
    or char_length(v_search) > 100
    or char_length(v_action) > 100
    or p_limit is null or p_limit not between 1 and 50
    or p_offset is null or p_offset < 0
  then
    raise exception 'Invalid log filters' using errcode = '22023';
  end if;

  with records as (
    select
      'auth'::text as source,
      a.id::text as event_id,
      a.created_at,
      case
        when a.payload->>'action' ~ '^[a-zA-Z0-9_. -]{1,100}$'
        then a.payload->>'action'
        else 'unclassified'
      end as action,
      case
        when coalesce(a.payload->>'actor_id', a.payload->>'user_id') ~*
          '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        then coalesce(a.payload->>'actor_id', a.payload->>'user_id')
        else null
      end as actor_id,
      null::text as target_id,
      null::text as organization_id,
      null::text as subject,
      'Authentication event recorded in Supabase Auth audit log.'::text as details,
      null::text as reason,
      null::text as previous_status,
      null::text as new_status
    from auth.audit_log_entries a
    where a.created_at >= now() - make_interval(days => p_days)

    union all

    select
      'staff'::text as source,
      s.id::text as event_id,
      s.created_at,
      case
        when s.action ~ '^[a-zA-Z0-9_. -]{1,100}$'
        then s.action
        else 'unclassified'
      end as action,
      s.actor_id::text,
      s.target_user_id::text,
      s.organization_id::text,
      coalesce(o.name, s.organization_id::text, s.target_user_id::text) as subject,
      'Organization staff access change recorded.'::text as details,
      null::text as reason,
      null::text as previous_status,
      null::text as new_status
    from public.kaisa_org_staff_audit_logs s
    left join public.kaisa_organizations o on o.id = s.organization_id
    where s.created_at >= now() - make_interval(days => p_days)

    union all

    select
      'accounts'::text as source,
      h.id::text as event_id,
      h.created_at,
      h.action,
      h.actor_id::text,
      h.account_id::text as target_id,
      null::text as organization_id,
      coalesce(nullif(btrim(rp_target.full_name), ''), u_target.email, h.account_id::text) as subject,
      'Account lifecycle transition recorded.'::text as details,
      h.reason,
      h.previous_status,
      h.new_status
    from kaisa_systems_private.account_lifecycle h
    left join auth.users u_target on u_target.id = h.account_id
    left join public.resident_profiles rp_target on rp_target.user_id = h.account_id
    where h.created_at >= now() - make_interval(days => p_days)

    union all

    select
      e.source,
      e.id::text as event_id,
      e.created_at,
      e.action,
      e.actor_id::text,
      null::text as target_id,
      null::text as organization_id,
      e.subject,
      e.details,
      e.reason,
      e.previous_status,
      e.new_status
    from kaisa_systems_private.systems_audit_events e
    where e.created_at >= now() - make_interval(days => p_days)
  ),
  enriched as (
    select
      r.*,
      u.email as actor_email,
      coalesce(
        u.email,
        nullif(btrim(rp.full_name), ''),
        nullif(btrim(u.raw_user_meta_data->>'full_name'), ''),
        r.actor_id
      ) as actor_name,
      case u.raw_app_meta_data->>'kaisa_lgu_role'
        when 'lgu_it_admin' then 'Systems Administrator'
        when 'lgu_verification_admin' then 'Community Affairs Administrator'
        when 'lgu_operations_admin' then 'Operations Administrator'
        else null
      end as actor_role
    from records r
    left join auth.users u on u.id::text = r.actor_id
    left join public.resident_profiles rp on rp.user_id = u.id
  ),
  filtered as (
    select *
    from enriched r
    where (p_source is null or r.source = p_source)
      and (v_action = '' or lower(r.action) = v_action)
      and (
        v_search = ''
        or strpos(lower(r.action), v_search) > 0
        or strpos(lower(coalesce(r.actor_id, '')), v_search) > 0
        or strpos(lower(coalesce(r.actor_email, '')), v_search) > 0
        or strpos(lower(coalesce(r.actor_name, '')), v_search) > 0
        or strpos(lower(coalesce(r.subject, '')), v_search) > 0
        or strpos(lower(coalesce(r.target_id, '')), v_search) > 0
        or strpos(lower(coalesce(r.event_id, '')), v_search) > 0
      )
  ),
  page as (
    select *
    from filtered
    order by created_at desc, source, event_id
    limit p_limit offset p_offset
  )
  select jsonb_build_object(
    'summary', (
      select jsonb_build_object(
        'total', count(*),
        'auth', count(*) filter (where source = 'auth'),
        'staff', count(*) filter (where source = 'staff'),
        'accounts', count(*) filter (where source = 'accounts'),
        'security', count(*) filter (where source = 'security'),
        'roles', count(*) filter (where source = 'roles'),
        'settings', count(*) filter (where source = 'settings')
      )
      from records
    ),
    'total', (select count(*) from filtered),
    'rows', coalesce(
      (select jsonb_agg(to_jsonb(p) order by p.created_at desc, p.source, p.event_id) from page p),
      '[]'::jsonb
    ),
    'as_of', now()
  ) into v_result;

  return v_result;
end;
$audit$;

create or replace function public.kaisa_systems_security_logs(
  p_days integer default 30,
  p_source text default null,
  p_search text default null,
  p_limit integer default 25,
  p_offset integer default 0,
  p_action text default null
)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select kaisa_systems_private.security_logs(
    p_days,
    p_source,
    p_search,
    p_limit,
    p_offset,
    p_action
  );
$$;

revoke all on function public.kaisa_systems_security_logs(integer, text, text, integer, integer, text)
  from public, anon, authenticated;
grant execute on function public.kaisa_systems_security_logs(integer, text, text, integer, integer, text)
  to authenticated;

notify pgrst, 'reload schema';

commit;
