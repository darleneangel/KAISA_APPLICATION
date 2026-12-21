begin;

create index kaisa_lgu_assignment_history_idx
  on kaisa_systems_private.systems_audit_events (subject, created_at desc, id desc)
  where source = 'roles' and action = 'LGU Administrator Assignment';

-- Compose with the existing PostgREST, Storage, and published-table guard.
create or replace function kaisa_systems_private.lifecycle_session_allowed()
returns boolean language sql stable security definer set search_path = ''
as $$
  select auth.uid() is null
    or (
      not exists(select 1 from kaisa_systems_private.account_lifecycle h where h.account_id = auth.uid())
      and not exists(
        select 1 from kaisa_systems_private.systems_audit_events a
        where a.source = 'roles' and a.action = 'LGU Administrator Assignment'
          and a.subject = auth.uid()::text
      )
    )
    or (
      not exists(select 1 from kaisa_systems_private.account_lifecycle h where h.account_id = auth.uid() and h.new_status = 'archived')
      and exists(
        select 1 from auth.users u join auth.sessions s on s.user_id = u.id
        where u.id = auth.uid() and s.id::text = auth.jwt()->>'session_id'
          and (s.not_after is null or s.not_after > now())
          and u.deleted_at is null and coalesce(u.banned_until, '-infinity') <= now()
          and (u.raw_app_meta_data->>'kaisa_lgu_role')
            is not distinct from (auth.jwt()->'app_metadata'->>'kaisa_lgu_role')
          and coalesce(u.raw_app_meta_data->'is_super_admin', 'false'::jsonb)
            = coalesce(auth.jwt()->'app_metadata'->'is_super_admin', 'false'::jsonb)
      )
    );
$$;

create view kaisa_systems_private.lgu_assignment_accounts as
select u.id, u.email,
  coalesce(nullif(btrim(p.full_name), ''), nullif(btrim(u.raw_user_meta_data->>'full_name'), ''), u.email) as name,
  u.last_sign_in_at,
  case when u.raw_app_meta_data->'is_super_admin' = 'true'::jsonb
    and u.raw_app_meta_data->>'kaisa_lgu_role' in ('lgu_verification_admin', 'lgu_operations_admin')
    then u.raw_app_meta_data->>'kaisa_lgu_role' end as role,
  case when u.deleted_at is not null or exists (
    select 1 from kaisa_systems_private.account_lifecycle h where h.account_id = u.id and h.new_status = 'archived'
  ) then 'archived' when u.banned_until > now() then 'suspended'
    when u.email_confirmed_at is null then 'unconfirmed' else 'active' end as account_status,
  u.deleted_at is not null as deleted,
  (u.raw_app_meta_data->>'kaisa_lgu_role' is null
    and coalesce(u.raw_app_meta_data->'is_super_admin', 'false'::jsonb) = 'false'::jsonb) as unassigned,
  a.id as version, a.created_at as changed_at, a.previous_status as previous_role,
  a.new_status as recorded_role,
  coalesce(nullif(btrim(actor.raw_user_meta_data->>'full_name'), ''), actor.email) as assigned_by
from auth.users u
left join public.resident_profiles p on p.user_id = u.id
left join lateral (
  select a.* from kaisa_systems_private.systems_audit_events a
  where a.source = 'roles' and a.action = 'LGU Administrator Assignment' and a.subject = u.id::text
  order by a.created_at desc, a.id desc limit 1
) a on true
left join auth.users actor on actor.id = a.actor_id;

create view kaisa_systems_private.lgu_assignment_history as
select a.id, a.subject as account_id, a.actor_id,
  coalesce(nullif(btrim(actor.raw_user_meta_data->>'full_name'), ''), actor.email) as administrator,
  coalesce(nullif(btrim(target.raw_user_meta_data->>'full_name'), ''), target.email) as target_name,
  a.previous_status as old_role, a.new_status as new_role, a.reason, a.created_at
from kaisa_systems_private.systems_audit_events a
left join auth.users actor on actor.id = a.actor_id
left join auth.users target on target.id::text = a.subject
where a.source = 'roles' and a.action = 'LGU Administrator Assignment';

revoke all on kaisa_systems_private.lgu_assignment_accounts,
  kaisa_systems_private.lgu_assignment_history from public, anon, authenticated;

create function public.kaisa_systems_lgu_assignments(
  p_search text default null, p_role text default null, p_status text default null,
  p_offset int default 0, p_eligible boolean default false
)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare needle text := lower(btrim(coalesce(p_search, '')));
begin
  perform kaisa_systems_private.require_account_admin();
  return (
    with directory as (
      select a.*, case when role is null then 'revoked' else account_status end as status,
        coalesce(role, previous_role, recorded_role) as display_role
      from kaisa_systems_private.lgu_assignment_accounts a
      where role is not null or version is not null
    ), matching as (
      select a.*, null::text as status, null::text as display_role
        from kaisa_systems_private.lgu_assignment_accounts a
        where p_eligible and length(needle) >= 2 and unassigned and account_status = 'active' and id <> auth.uid()
      union all
      select * from directory where not p_eligible
        and (p_role is null or display_role = p_role) and (p_status is null or status = p_status)
    ), filtered as (
      select * from matching
      where needle = '' or strpos(lower(concat_ws(' ', name, email, id)), needle) > 0
    )
    select jsonb_build_object(
      'rows', coalesce((select jsonb_agg(to_jsonb(r) order by r.changed_at desc nulls last, r.name, r.id)
        from (select * from filtered order by changed_at desc nulls last, name, id
          limit case when p_eligible then 8 else 15 end offset greatest(p_offset, 0)) r), '[]'::jsonb),
      'total', (select count(*) from filtered),
      'summary', case when not p_eligible then (select jsonb_build_object(
        'community', count(*) filter (where role = 'lgu_verification_admin' and status = 'active'),
        'operations', count(*) filter (where role = 'lgu_operations_admin' and status = 'active'),
        'revoked', count(*) filter (where status = 'revoked')
      ) from directory) end,
      'activity', case when not p_eligible then coalesce((
        select jsonb_agg(to_jsonb(h) order by h.created_at desc, h.id desc)
        from (select * from kaisa_systems_private.lgu_assignment_history
          order by created_at desc, id desc limit 5) h
      ), '[]'::jsonb) end
    )
  );
end;
$$;

create function public.kaisa_systems_lgu_assignment_details(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
begin
  perform kaisa_systems_private.require_account_admin();
  return (select to_jsonb(a) || jsonb_build_object('history', coalesce((
    select jsonb_agg(to_jsonb(h) order by h.created_at desc, h.id desc)
    from kaisa_systems_private.lgu_assignment_history h where h.account_id = p_id::text
  ), '[]'::jsonb))
  from kaisa_systems_private.lgu_assignment_accounts a
  where a.id = p_id and (a.role is not null or a.version is not null));
end;
$$;

create function public.kaisa_systems_lgu_assignment_change(
  p_id uuid, p_role text, p_expected_role text, p_version uuid, p_reason text
)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  target kaisa_systems_private.lgu_assignment_accounts%rowtype;
  reason text := btrim(coalesce(p_reason, ''));
begin
  perform kaisa_systems_private.require_account_admin();
  if p_id is null or p_id = auth.uid() then
    raise exception 'Choose a different account' using errcode = '42501';
  end if;
  if length(reason) not between 1 and 500
    or (p_role is not null and p_role not in ('lgu_verification_admin', 'lgu_operations_admin')) then
    raise exception 'Choose an authorized role and provide a reason' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('kaisa.systems.account.lifecycle', 0));
  perform kaisa_systems_private.require_account_admin();
  perform 1 from auth.users where id = p_id for update;
  select * into target from kaisa_systems_private.lgu_assignment_accounts where id = p_id;
  if not found or target.deleted or (target.role is null and not target.unassigned) then
    raise exception 'This account cannot be managed here' using errcode = '42501';
  end if;
  if target.role is distinct from p_expected_role or target.version is distinct from p_version then
    raise exception 'This assignment changed. Refresh and try again' using errcode = '40001';
  end if;
  if target.role is not distinct from p_role or (p_role is not null and target.account_status <> 'active') then
    raise exception 'Choose a different role for an active, confirmed account' using errcode = '22023';
  end if;

  update auth.users
  set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb) - 'is_super_admin' - 'kaisa_lgu_role'
    || case when p_role is null then '{}'::jsonb
      else jsonb_build_object('is_super_admin', true, 'kaisa_lgu_role', p_role) end,
    updated_at = clock_timestamp()
  where id = p_id;

  delete from auth.sessions where user_id = p_id;
  insert into kaisa_systems_private.systems_audit_events
    (source, action, actor_id, subject, details, reason, previous_status, new_status, created_at)
  values ('roles', 'LGU Administrator Assignment', auth.uid(), p_id::text,
    case when p_role is null then 'Assignment revoked' when target.role is null then 'Role assigned' else 'Assigned role changed' end,
    reason, target.role, p_role, clock_timestamp());
end;
$$;

revoke all on function public.kaisa_systems_lgu_assignments(text,text,text,int,boolean),
  public.kaisa_systems_lgu_assignment_details(uuid),
  public.kaisa_systems_lgu_assignment_change(uuid,text,text,uuid,text) from public, anon, authenticated;
grant execute on function public.kaisa_systems_lgu_assignments(text,text,text,int,boolean),
  public.kaisa_systems_lgu_assignment_details(uuid),
  public.kaisa_systems_lgu_assignment_change(uuid,text,text,uuid,text) to authenticated;

notify pgrst, 'reload schema';
commit;
