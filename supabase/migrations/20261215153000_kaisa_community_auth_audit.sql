begin;

create table if not exists public.kaisa_community_auth_audit (
  id uuid primary key default gen_random_uuid(),
  admin_user_id uuid not null references auth.users(id) on delete cascade,
  action text not null check (action in ('Login', 'Logout', 'Session Expired')),
  subject text not null default 'Community Affairs Workspace',
  details text not null check (char_length(btrim(details)) between 1 and 400),
  session_id uuid,
  created_at timestamptz not null default now()
);

create unique index if not exists kaisa_community_auth_audit_session_login_idx
  on public.kaisa_community_auth_audit (session_id, action)
  where session_id is not null and action = 'Login';

create unique index if not exists kaisa_community_auth_audit_session_logout_idx
  on public.kaisa_community_auth_audit (session_id, action)
  where session_id is not null and action in ('Logout', 'Session Expired');

create index if not exists kaisa_community_auth_audit_created_idx
  on public.kaisa_community_auth_audit (created_at desc);

alter table public.kaisa_community_auth_audit enable row level security;
revoke all on public.kaisa_community_auth_audit from public, anon, authenticated;
grant select on public.kaisa_community_auth_audit to authenticated;

do $$
begin
  if not exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename = 'kaisa_community_auth_audit'
      and policyname = 'kaisa_community_auth_audit_select'
  ) then
    create policy kaisa_community_auth_audit_select
      on public.kaisa_community_auth_audit
      for select to authenticated
      using (kaisa_monitoring_private.is_community_admin());
  end if;
end;
$$;

do $$
begin
  if not exists (
    select 1
    from pg_publication_tables p
    where p.pubname = 'supabase_realtime'
      and p.schemaname = 'public'
      and p.tablename = 'kaisa_community_auth_audit'
  ) then
    alter publication supabase_realtime add table public.kaisa_community_auth_audit;
  end if;
end;
$$;

create or replace function kaisa_monitoring_private.log_community_auth_event(
  p_action text,
  p_details text default null,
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
  v_user_email text;
  v_details text;
begin
  perform kaisa_monitoring_private.require_community_assignments();

  if p_action is null or p_action not in ('Login', 'Logout', 'Session Expired') then
    raise exception 'Invalid authentication audit action.' using errcode = '22023';
  end if;

  select u.email into v_user_email
  from auth.users u
  where u.id = v_uid;

  v_details := coalesce(
    nullif(left(btrim(coalesce(p_details, '')), 400), ''),
    case p_action
      when 'Login' then 'Administrator authenticated into Community Affairs workspace'
      when 'Logout' then 'Administrator explicitly signed out of Community Affairs workspace'
      else 'Administrator session signed out automatically after inactivity timeout'
    end
  );

  insert into public.kaisa_community_auth_audit (
    admin_user_id,
    action,
    subject,
    details,
    session_id
  )
  values (
    v_uid,
    p_action,
    coalesce(nullif(btrim(v_user_email), ''), 'Administrator account'),
    v_details,
    p_session_id
  )
  on conflict do nothing;
end;
$$;

revoke all on function kaisa_monitoring_private.log_community_auth_event(text, text, uuid) from public, anon;
grant execute on function kaisa_monitoring_private.log_community_auth_event(text, text, uuid) to authenticated;

create or replace function public.kaisa_community_log_auth_event(
  p_action text,
  p_details text default null,
  p_session_id uuid default null
)
returns void
language sql
volatile
set search_path = ''
as $$
  select kaisa_monitoring_private.log_community_auth_event(p_action, p_details, p_session_id);
$$;

revoke all on function public.kaisa_community_log_auth_event(text, text, uuid) from public, anon;
grant execute on function public.kaisa_community_log_auth_event(text, text, uuid) to authenticated;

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
as $$
declare
  result jsonb;
begin
  perform kaisa_monitoring_private.require_community_assignments();

  if p_offset is null
    or p_offset < 0
    or p_module is null
    or p_module not in (
      'All',
      'Organization Registry',
      'Admin Assignments',
      'Identity Verification',
      'Authentication'
    )
    or p_days is null
    or p_days not in (0, 7, 30, 90)
    or length(coalesce(p_query, '')) > 200
  then
    raise exception 'Invalid audit filter' using errcode = '22023';
  end if;

  with events as (
    select
      h.id,
      h.created_at,
      'Organization Registry'::text as category,
      h.action,
      h.organization_name as subject,
      h.organization_id::text as reference,
      h.performed_by,
      case
        when h.action = 'Edited' then 'Changed fields: ' || array_to_string(h.changed_fields, ', ')
        else 'Organization record created'
      end as details,
      null::text as previous_value,
      null::text as new_value,
      null::text as affected_user
    from kaisa_monitoring_private.organization_record_audit h

    union all

    select
      h.id,
      h.created_at,
      'Organization Registry'::text as category,
      case
        when h.new_status = 'published' and h.previous_status = 'unpublished' then 'Republished'
        when h.new_status = 'published' then 'Published'
        when h.new_status = 'unpublished' then 'Unpublished'
        when h.new_status = 'archived' then 'Archived'
        else 'Status changed'
      end as action,
      coalesce(o.name, h.organization_id::text) as subject,
      h.organization_id::text as reference,
      h.performed_by,
      h.reason as details,
      h.previous_status as previous_value,
      h.new_status as new_value,
      null::text as affected_user
    from kaisa_monitoring_private.organization_status_history h
    left join public.kaisa_organizations o on o.id = h.organization_id

    union all

    select
      h.id,
      h.created_at,
      'Admin Assignments'::text as category,
      h.action,
      coalesce(o.name, h.organization_id::text) as subject,
      h.organization_id::text as reference,
      h.performed_by,
      concat_ws(
        ' | ',
        h.reason,
        case
          when nullif(h.authorization_reference, '') is not null
          then 'Authorization reference: ' || h.authorization_reference
        end
      ) as details,
      h.previous_role as previous_value,
      h.new_role as new_value,
      coalesce(r.full_name, h.user_id::text) as affected_user
    from kaisa_monitoring_private.admin_assignment_history h
    left join public.kaisa_organizations o on o.id = h.organization_id
    left join public.resident_profiles r on r.user_id = h.user_id

    union all

    select
      r.id,
      r.reviewed_at as created_at,
      'Identity Verification'::text as category,
      case
        when r.status = 'approved' then 'Approved Identity Verification'
        else 'Disapproved Identity Verification'
      end as action,
      coalesce(nullif(btrim(rp.full_name), ''), 'Resident Verification Request') as subject,
      r.id::text as reference,
      r.reviewed_by as performed_by,
      coalesce(nullif(btrim(r.review_note), ''), 'Verification decision recorded') as details,
      'pending'::text as previous_value,
      r.status as new_value,
      coalesce(nullif(btrim(rp.full_name), ''), r.user_id::text) as affected_user
    from public.kaisa_identity_requests r
    left join public.resident_profiles rp on rp.user_id = r.user_id
    where r.reviewed_at is not null
      and r.status in ('approved', 'rejected')

    union all

    select
      a.id,
      a.created_at,
      'Authentication'::text as category,
      a.action,
      a.subject,
      coalesce(a.session_id::text, a.id::text) as reference,
      a.admin_user_id as performed_by,
      a.details,
      null::text as previous_value,
      null::text as new_value,
      null::text as affected_user
    from public.kaisa_community_auth_audit a
  ),
  labeled as (
    select
      e.*,
      coalesce(
        nullif(btrim(cas.display_name), ''),
        nullif(btrim(rp.full_name), ''),
        nullif(btrim(u.raw_user_meta_data->>'full_name'), ''),
        u.email,
        e.performed_by::text,
        'Unknown administrator'
      ) as actor,
      case u.raw_app_meta_data->>'kaisa_lgu_role'
        when 'lgu_verification_admin' then 'Community Affairs Administrator'
        when 'lgu_operations_admin' then 'Operations Administrator'
        when 'lgu_it_admin' then 'Systems Administrator'
        else null
      end as actor_role
    from events e
    left join auth.users u on u.id = e.performed_by
    left join public.kaisa_community_admin_settings cas on cas.user_id = e.performed_by
    left join public.resident_profiles rp on rp.user_id = e.performed_by
  ),
  filtered as (
    select *
    from labeled
    where (p_module = 'All' or category = p_module)
      and (p_days = 0 or created_at >= now() - make_interval(days => p_days))
      and (
        coalesce(p_query, '') = ''
        or strpos(
          lower(concat_ws(' ', action, subject, reference, details, actor, actor_role, affected_user, performed_by::text)),
          lower(p_query)
        ) > 0
      )
  ),
  page as (
    select *
    from filtered
    order by created_at desc, category, id desc
    limit 50 offset p_offset
  )
  select jsonb_build_object(
    'total', (select count(*) from filtered),
    'registry', (select count(*) from filtered where category = 'Organization Registry'),
    'assignments', (select count(*) from filtered where category = 'Admin Assignments'),
    'identity', (select count(*) from filtered where category = 'Identity Verification'),
    'authentication', (select count(*) from filtered where category = 'Authentication'),
    'rows', coalesce((select jsonb_agg(to_jsonb(page) order by created_at desc, category, id desc) from page), '[]'::jsonb)
  ) into result;

  return result;
end;
$$;

notify pgrst, 'reload schema';

commit;
