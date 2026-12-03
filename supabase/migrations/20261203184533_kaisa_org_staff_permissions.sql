-- Organization-scoped staff permissions and auditable staff administration.
-- Existing Admin and Super Admin authorization remains unchanged.

create table if not exists public.kaisa_org_staff_permission_grants (
  organization_id uuid not null references public.kaisa_organizations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  permission_key text not null,
  granted_by uuid not null references auth.users(id),
  granted_at timestamptz not null default now(),
  primary key (organization_id, user_id, permission_key),
  constraint kaisa_org_staff_permission_key check (permission_key in (
    'events.view',
    'attendance.scan',
    'reports.view',
    'reports.export',
    'organization.edit_profile'
  ))
);

create table if not exists public.kaisa_org_staff_designations (
  organization_id uuid not null references public.kaisa_organizations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  designation text not null check (char_length(btrim(designation)) between 1 and 80),
  updated_by uuid not null references auth.users(id),
  updated_at timestamptz not null default now(),
  primary key (organization_id, user_id)
);

create table if not exists public.kaisa_org_staff_audit_logs (
  id bigint generated always as identity primary key,
  organization_id uuid not null references public.kaisa_organizations(id) on delete cascade,
  actor_id uuid references auth.users(id) on delete set null,
  target_user_id uuid references auth.users(id) on delete set null,
  action text not null,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists kaisa_org_staff_audit_org_created
  on public.kaisa_org_staff_audit_logs(organization_id, created_at desc);

alter table public.kaisa_org_staff_permission_grants enable row level security;
alter table public.kaisa_org_staff_designations enable row level security;
alter table public.kaisa_org_staff_audit_logs enable row level security;
revoke all on public.kaisa_org_staff_permission_grants,
  public.kaisa_org_staff_designations,
  public.kaisa_org_staff_audit_logs from anon, authenticated;

alter table public.kaisa_org_staff_invitations
  add column if not exists proposed_designation text not null default 'Officer',
  add column if not exists proposed_permissions text[] not null default '{}';

update public.kaisa_org_staff_invitations
set proposed_designation = case when proposed_role = 'Admin' then 'Administrator' else 'Officer' end
where proposed_designation is null or btrim(proposed_designation) = '';

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'kaisa_org_invite_designation_length'
      and conrelid = 'public.kaisa_org_staff_invitations'::regclass
  ) then
    alter table public.kaisa_org_staff_invitations
      add constraint kaisa_org_invite_designation_length
      check (char_length(btrim(proposed_designation)) between 1 and 80);
  end if;
  if not exists (
    select 1 from pg_constraint
    where conname = 'kaisa_org_invite_permission_keys'
      and conrelid = 'public.kaisa_org_staff_invitations'::regclass
  ) then
    alter table public.kaisa_org_staff_invitations
      add constraint kaisa_org_invite_permission_keys
      check (proposed_permissions <@ array[
        'events.view',
        'attendance.scan',
        'reports.view',
        'reports.export',
        'organization.edit_profile'
      ]::text[]);
  end if;
  if not exists (
    select 1 from pg_constraint
    where conname = 'kaisa_org_invite_admin_no_permissions'
      and conrelid = 'public.kaisa_org_staff_invitations'::regclass
  ) then
    alter table public.kaisa_org_staff_invitations
      add constraint kaisa_org_invite_admin_no_permissions
      check (proposed_role <> 'Admin' or cardinality(proposed_permissions) = 0);
  end if;
end $$;

create or replace function public.kaisa_org_has_permission(
  p_organization_id uuid,
  p_permission_key text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() is not null and (
    public.kaisa_admin_is_allowed(p_organization_id)
    or (
      p_permission_key in (
        'events.view',
        'attendance.scan',
        'reports.view',
        'reports.export',
        'organization.edit_profile'
      )
      and exists (
        select 1
        from public.kaisa_organization_memberships m
        join public.kaisa_org_staff_permission_grants g
          on g.organization_id = m.organization_id and g.user_id = m.user_id
        where m.organization_id = p_organization_id
          and m.user_id = auth.uid()
          and m.status = 'approved'
          and m.role = 'Officer'
          and g.permission_key = p_permission_key
      )
    )
  );
$$;

create or replace function public.kaisa_org_staff_access_context(
  p_organization_id uuid,
  p_required_permissions text[] default '{}'
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_is_admin boolean;
  v_role text;
  v_permissions text[];
  v_allowed text[] := array[
    'events.view',
    'attendance.scan',
    'reports.view',
    'reports.export',
    'organization.edit_profile'
  ]::text[];
begin
  if auth.uid() is null then raise exception 'KAISA_LOGIN_REQUIRED'; end if;
  if exists (
    select 1 from unnest(coalesce(p_required_permissions, array[]::text[])) requested(permission_key)
    where requested.permission_key is null
      or not (requested.permission_key = any(v_allowed))
  ) then raise exception 'KAISA_INVALID_PERMISSION'; end if;

  v_is_admin := public.kaisa_admin_is_allowed(p_organization_id);
  select m.role into v_role
  from public.kaisa_organization_memberships m
  join public.kaisa_organizations o on o.id = m.organization_id
  where m.organization_id = p_organization_id
    and m.user_id = auth.uid()
    and m.status = 'approved'
    and o.status = 'published'
    and m.role in ('Admin', 'Officer');

  if v_role is null then raise exception 'KAISA_ORG_ADMIN_NOT_AUTHORIZED'; end if;

  select coalesce(array_agg(g.permission_key order by g.permission_key), array[]::text[])
  into v_permissions
  from public.kaisa_org_staff_permission_grants g
  where g.organization_id = p_organization_id and g.user_id = auth.uid();

  return jsonb_build_object(
    'role', v_role,
    'is_admin', v_is_admin,
    'permissions', case when v_is_admin then to_jsonb(v_allowed) else to_jsonb(v_permissions) end,
    'can_access', v_is_admin or (
      v_role = 'Officer'
      and coalesce(v_permissions, array[]::text[])
        && coalesce(p_required_permissions, array[]::text[])
    )
  );
end;
$$;

create or replace function public.kaisa_org_admin_staff_workspace(p_organization_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_staff jsonb;
  v_invitations jsonb;
  v_audit jsonb;
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'KAISA_ADMIN_REQUIRED';
  end if;

  select coalesce(jsonb_agg(to_jsonb(s) order by s.role, s.full_name), '[]'::jsonb)
  into v_staff
  from (
    select m.user_id,
      trim(concat_ws(' ', p.first_name, p.last_name)) as full_name,
      u.email,
      m.role,
      coalesce(d.designation, m.role) as designation,
      coalesce(array_agg(distinct g.permission_key)
        filter (where g.permission_key is not null), array[]::text[]) as permissions,
      m.reviewed_at as joined_at
    from public.kaisa_organization_memberships m
    join auth.users u on u.id = m.user_id
    left join public.resident_profiles p on p.user_id = m.user_id
    left join public.kaisa_org_staff_designations d
      on d.organization_id = m.organization_id and d.user_id = m.user_id
    left join public.kaisa_org_staff_permission_grants g
      on g.organization_id = m.organization_id and g.user_id = m.user_id
    where m.organization_id = p_organization_id
      and m.status = 'approved'
      and m.role in ('Admin', 'Officer')
    group by m.user_id, p.first_name, p.last_name, u.email, m.role,
      d.designation, m.reviewed_at
  ) s;

  select coalesce(jsonb_agg(to_jsonb(i) order by i.created_at desc), '[]'::jsonb)
  into v_invitations
  from (
    select i.id, i.invited_user_id, i.invited_by,
      trim(concat_ws(' ', p.first_name, p.last_name)) as full_name,
      u.email, i.proposed_role as role, i.proposed_designation as designation,
      i.proposed_permissions as permissions, i.note,
      case when i.status = 'pending' and i.expires_at <= now()
        then 'expired' else i.status end as status,
      i.created_at, i.expires_at, i.responded_at, i.reviewed_at
    from public.kaisa_org_staff_invitations i
    join auth.users u on u.id = i.invited_user_id
    left join public.resident_profiles p on p.user_id = i.invited_user_id
    where i.organization_id = p_organization_id
  ) i;

  select coalesce(jsonb_agg(to_jsonb(a) order by a.created_at desc), '[]'::jsonb)
  into v_audit
  from (
    select l.id, l.actor_id, l.target_user_id, l.action, l.details, l.created_at,
      nullif(trim(concat_ws(' ', ap.first_name, ap.last_name)), '') as actor_name,
      nullif(trim(concat_ws(' ', tp.first_name, tp.last_name)), '') as target_name
    from public.kaisa_org_staff_audit_logs l
    left join public.resident_profiles ap on ap.user_id = l.actor_id
    left join public.resident_profiles tp on tp.user_id = l.target_user_id
    where l.organization_id = p_organization_id
    order by l.created_at desc
    limit 200
  ) a;

  return jsonb_build_object(
    'staff', v_staff,
    'invitations', v_invitations,
    'audit', v_audit
  );
end;
$$;

create or replace function public.kaisa_org_staff_invitation_audit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_action text;
  v_details jsonb;
begin
  if tg_op = 'INSERT' then
    v_action := 'invitation_created';
    v_details := jsonb_build_object(
      'invitation_id', new.id,
      'role', new.proposed_role,
      'designation', new.proposed_designation,
      'permissions', new.proposed_permissions,
      'status', new.status
    );
    insert into public.kaisa_org_staff_audit_logs(
      organization_id, actor_id, target_user_id, action, details
    ) values (
      new.organization_id, coalesce(auth.uid(), new.invited_by),
      new.invited_user_id, v_action, v_details
    );
  elsif old.status is distinct from new.status then
    v_action := 'invitation_status_changed';
    v_details := jsonb_build_object(
      'invitation_id', new.id,
      'role', new.proposed_role,
      'from', old.status,
      'to', new.status
    );
    insert into public.kaisa_org_staff_audit_logs(
      organization_id, actor_id, target_user_id, action, details
    ) values (
      new.organization_id,
      coalesce(auth.uid(), new.reviewed_by, new.invited_by),
      new.invited_user_id, v_action, v_details
    );
  end if;
  return new;
end;
$$;

drop trigger if exists kaisa_org_staff_invitation_audit
  on public.kaisa_org_staff_invitations;
create trigger kaisa_org_staff_invitation_audit
after insert or update on public.kaisa_org_staff_invitations
for each row execute function public.kaisa_org_staff_invitation_audit();

insert into public.kaisa_org_staff_audit_logs(
  organization_id, actor_id, target_user_id, action, details, created_at
)
select i.organization_id, i.invited_by, i.invited_user_id,
  'invitation_record_imported',
  jsonb_build_object(
    'invitation_id', i.id,
    'role', i.proposed_role,
    'designation', i.proposed_designation,
    'permissions', i.proposed_permissions,
    'status', i.status
  ),
  i.created_at
from public.kaisa_org_staff_invitations i
where not exists (
  select 1 from public.kaisa_org_staff_audit_logs l
  where l.organization_id = i.organization_id
    and l.action = 'invitation_record_imported'
    and l.details ->> 'invitation_id' = i.id::text
);

create or replace function public.kaisa_org_admin_invite_staff(
  p_organization_id uuid,
  p_user_id uuid,
  p_role text,
  p_designation text,
  p_permissions text[],
  p_note text default ''
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_designation text := btrim(coalesce(p_designation, ''));
  v_permissions text[];
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'KAISA_ADMIN_REQUIRED';
  end if;
  if p_role is null or p_role not in ('Officer', 'Admin') then
    raise exception 'KAISA_INVALID_ROLE';
  end if;
  if p_user_id is null or p_user_id = auth.uid() then raise exception 'KAISA_CANNOT_INVITE_SELF'; end if;
  if not public.kaisa_is_tier2(p_user_id) then raise exception 'KAISA_INVITEE_TIER2_REQUIRED'; end if;
  if char_length(v_designation) not between 1 and 80 then raise exception 'KAISA_INVALID_DESIGNATION'; end if;
  if char_length(coalesce(p_note, '')) > 500 then raise exception 'KAISA_NOTE_TOO_LONG'; end if;

  select coalesce(array_agg(distinct permission_key order by permission_key), array[]::text[])
  into v_permissions
  from unnest(coalesce(p_permissions, array[]::text[])) as requested(permission_key);

  if 'reports.export' = any(v_permissions)
    and not ('reports.view' = any(v_permissions)) then
    v_permissions := array_append(v_permissions, 'reports.view');
  end if;
  if exists (
    select 1 from unnest(v_permissions) requested(permission_key)
    where requested.permission_key is null or requested.permission_key not in (
      'events.view', 'attendance.scan', 'reports.view', 'reports.export',
      'organization.edit_profile'
    )
  ) then raise exception 'KAISA_INVALID_PERMISSION'; end if;
  if p_role = 'Admin' and cardinality(v_permissions) > 0 then
    raise exception 'KAISA_ADMIN_ROLE_USES_SUPERADMIN_REVIEW';
  end if;
  if exists (
    select 1 from public.kaisa_organization_memberships m
    where m.organization_id = p_organization_id and m.user_id = p_user_id
      and m.status = 'approved' and m.role in ('Admin', 'Officer')
  ) then raise exception 'KAISA_ALREADY_STAFF'; end if;

  update public.kaisa_org_staff_invitations
  set status = 'expired'
  where organization_id = p_organization_id and invited_user_id = p_user_id
    and status = 'pending' and expires_at <= now();
  if exists (
    select 1 from public.kaisa_org_staff_invitations i
    where i.organization_id = p_organization_id
      and i.invited_user_id = p_user_id
      and i.status in ('pending', 'pending_superadmin')
  ) then raise exception 'KAISA_INVITATION_ALREADY_OPEN'; end if;

  insert into public.kaisa_org_staff_invitations(
    organization_id, invited_user_id, invited_by, proposed_role,
    proposed_designation, proposed_permissions, note
  ) values (
    p_organization_id, p_user_id, auth.uid(), p_role, v_designation,
    case when p_role = 'Admin' then array[]::text[] else v_permissions end,
    coalesce(p_note, '')
  ) returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.kaisa_org_send_staff_invite(
  p_organization_id uuid,
  p_user_id uuid,
  p_role text,
  p_note text default ''
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
begin
  return public.kaisa_org_admin_invite_staff(
    p_organization_id,
    p_user_id,
    p_role,
    case when p_role = 'Admin' then 'Administrator' else 'Officer' end,
    array[]::text[],
    coalesce(p_note, '')
  );
end;
$$;

create or replace function public.kaisa_org_admin_resend_staff_invite(p_invitation_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_previous public.kaisa_org_staff_invitations%rowtype;
  v_new_id uuid;
begin
  select * into v_previous
  from public.kaisa_org_staff_invitations
  where id = p_invitation_id
  for update;
  if not found then raise exception 'KAISA_INVITATION_NOT_FOUND'; end if;
  if not public.kaisa_admin_is_allowed(v_previous.organization_id) then
    raise exception 'KAISA_ADMIN_REQUIRED';
  end if;
  if v_previous.status = 'pending' and v_previous.expires_at <= now() then
    update public.kaisa_org_staff_invitations
    set status = 'expired'
    where id = v_previous.id;
    v_previous.status := 'expired';
  end if;
  if v_previous.status not in ('declined', 'rejected', 'cancelled', 'expired') then
    raise exception 'KAISA_INVITATION_NOT_RESENDABLE';
  end if;
  if not public.kaisa_is_tier2(v_previous.invited_user_id) then
    raise exception 'KAISA_INVITEE_TIER2_REQUIRED';
  end if;
  if exists (
    select 1 from public.kaisa_org_staff_invitations i
    where i.organization_id = v_previous.organization_id
      and i.invited_user_id = v_previous.invited_user_id
      and i.status in ('pending', 'pending_superadmin')
  ) then raise exception 'KAISA_INVITATION_ALREADY_OPEN'; end if;
  if exists (
    select 1 from public.kaisa_organization_memberships m
    where m.organization_id = v_previous.organization_id
      and m.user_id = v_previous.invited_user_id
      and m.status = 'approved' and m.role in ('Admin', 'Officer')
  ) then raise exception 'KAISA_ALREADY_STAFF'; end if;

  insert into public.kaisa_org_staff_invitations(
    organization_id, invited_user_id, invited_by, proposed_role,
    proposed_designation, proposed_permissions, note
  ) values (
    v_previous.organization_id, v_previous.invited_user_id, auth.uid(),
    v_previous.proposed_role, v_previous.proposed_designation,
    v_previous.proposed_permissions, v_previous.note
  ) returning id into v_new_id;
  return v_new_id;
end;
$$;

create or replace function public.kaisa_org_admin_cancel_staff_invite(p_invitation_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_invitation public.kaisa_org_staff_invitations%rowtype;
begin
  select * into v_invitation
  from public.kaisa_org_staff_invitations
  where id = p_invitation_id
  for update;
  if not found then raise exception 'KAISA_INVITATION_NOT_FOUND'; end if;
  if not public.kaisa_admin_is_allowed(v_invitation.organization_id) then
    raise exception 'KAISA_ADMIN_REQUIRED';
  end if;
  if v_invitation.status not in ('pending', 'pending_superadmin') then
    raise exception 'KAISA_INVITATION_NOT_CANCELLABLE';
  end if;
  update public.kaisa_org_staff_invitations
  set status = 'cancelled'
  where id = v_invitation.id;
end;
$$;

create or replace function public.kaisa_org_admin_update_staff_permissions(
  p_organization_id uuid,
  p_user_id uuid,
  p_designation text,
  p_permissions text[]
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_designation text := btrim(coalesce(p_designation, ''));
  v_permissions text[];
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'KAISA_ADMIN_REQUIRED';
  end if;
  if p_user_id = auth.uid() then raise exception 'KAISA_CANNOT_EDIT_SELF'; end if;
  if char_length(v_designation) not between 1 and 80 then raise exception 'KAISA_INVALID_DESIGNATION'; end if;
  if not exists (
    select 1 from public.kaisa_organization_memberships m
    where m.organization_id = p_organization_id and m.user_id = p_user_id
      and m.status = 'approved' and m.role = 'Officer'
  ) then raise exception 'KAISA_OFFICER_NOT_FOUND'; end if;

  select coalesce(array_agg(distinct permission_key order by permission_key), array[]::text[])
  into v_permissions
  from unnest(coalesce(p_permissions, array[]::text[])) as requested(permission_key);
  if 'reports.export' = any(v_permissions)
    and not ('reports.view' = any(v_permissions)) then
    v_permissions := array_append(v_permissions, 'reports.view');
  end if;
  if exists (
    select 1 from unnest(v_permissions) requested(permission_key)
    where requested.permission_key is null or requested.permission_key not in (
      'events.view', 'attendance.scan', 'reports.view', 'reports.export',
      'organization.edit_profile'
    )
  ) then raise exception 'KAISA_INVALID_PERMISSION'; end if;

  insert into public.kaisa_org_staff_designations(
    organization_id, user_id, designation, updated_by, updated_at
  ) values (p_organization_id, p_user_id, v_designation, auth.uid(), now())
  on conflict (organization_id, user_id) do update
  set designation = excluded.designation,
      updated_by = excluded.updated_by,
      updated_at = excluded.updated_at;

  delete from public.kaisa_org_staff_permission_grants
  where organization_id = p_organization_id and user_id = p_user_id;
  insert into public.kaisa_org_staff_permission_grants(
    organization_id, user_id, permission_key, granted_by
  )
  select p_organization_id, p_user_id, permission_key, auth.uid()
  from unnest(v_permissions) as requested(permission_key);

  insert into public.kaisa_org_staff_audit_logs(
    organization_id, actor_id, target_user_id, action, details
  ) values (
    p_organization_id, auth.uid(), p_user_id, 'staff_permissions_updated',
    jsonb_build_object('designation', v_designation, 'permissions', v_permissions)
  );
end;
$$;

create or replace function public.kaisa_org_admin_revoke_staff(
  p_organization_id uuid,
  p_user_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'KAISA_ADMIN_REQUIRED';
  end if;
  if p_user_id = auth.uid() then raise exception 'KAISA_CANNOT_REVOKE_SELF'; end if;
  update public.kaisa_organization_memberships
  set role = 'Member'
  where organization_id = p_organization_id and user_id = p_user_id
    and status = 'approved' and role = 'Officer';
  if not found then raise exception 'KAISA_OFFICER_NOT_FOUND'; end if;

  delete from public.kaisa_org_staff_permission_grants
  where organization_id = p_organization_id and user_id = p_user_id;
  delete from public.kaisa_org_staff_designations
  where organization_id = p_organization_id and user_id = p_user_id;
  insert into public.kaisa_org_staff_audit_logs(
    organization_id, actor_id, target_user_id, action, details
  ) values (
    p_organization_id, auth.uid(), p_user_id, 'staff_access_revoked',
    jsonb_build_object('role', 'Officer')
  );
end;
$$;

create or replace function public.kaisa_my_staff_invitations()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', i.id,
    'organization_id', i.organization_id,
    'organization_name', o.name,
    'role', i.proposed_role,
    'designation', i.proposed_designation,
    'permissions', i.proposed_permissions,
    'note', i.note,
    'status', i.status,
    'created_at', i.created_at,
    'expires_at', i.expires_at
  ) order by i.created_at desc), '[]'::jsonb)
  from public.kaisa_org_staff_invitations i
  join public.kaisa_organizations o on o.id = i.organization_id
  where i.invited_user_id = auth.uid()
    and i.status in ('pending', 'pending_superadmin');
$$;

create or replace function public.kaisa_org_respond_staff_invite(
  p_invitation_id uuid,
  p_accept boolean
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  i public.kaisa_org_staff_invitations%rowtype;
begin
  select * into i
  from public.kaisa_org_staff_invitations
  where id = p_invitation_id
  for update;
  if not found or i.invited_user_id is distinct from auth.uid() then
    raise exception 'KAISA_INVITATION_NOT_FOUND';
  end if;
  if p_accept is null then raise exception 'KAISA_INVALID_RESPONSE'; end if;
  if i.status <> 'pending' then raise exception 'KAISA_INVITATION_NOT_PENDING'; end if;
  if i.expires_at <= now() then
    update public.kaisa_org_staff_invitations set status = 'expired' where id = i.id;
    return 'expired';
  end if;
  if not p_accept then
    update public.kaisa_org_staff_invitations
    set status = 'declined', responded_at = now()
    where id = i.id;
    return 'declined';
  end if;
  if not public.kaisa_is_tier2(auth.uid()) then raise exception 'KAISA_TIER2_REQUIRED'; end if;
  if i.proposed_role = 'Admin' then
    update public.kaisa_org_staff_invitations
    set status = 'pending_superadmin', responded_at = now()
    where id = i.id;
    return 'pending_superadmin';
  end if;

  insert into public.kaisa_organization_memberships(
    organization_id, user_id, role, status, reviewed_at, reviewed_by
  ) values (
    i.organization_id, auth.uid(), 'Officer', 'approved', now(), i.invited_by
  )
  on conflict (organization_id, user_id) do update
  set role = 'Officer', status = 'approved',
      reviewed_at = now(), reviewed_by = i.invited_by
  where public.kaisa_organization_memberships.role <> 'Admin';

  if exists (
    select 1 from public.kaisa_organization_memberships m
    where m.organization_id = i.organization_id
      and m.user_id = auth.uid() and m.status = 'approved' and m.role = 'Officer'
  ) then
    insert into public.kaisa_org_staff_designations(
      organization_id, user_id, designation, updated_by
    ) values (i.organization_id, auth.uid(), i.proposed_designation, i.invited_by)
    on conflict (organization_id, user_id) do update
    set designation = excluded.designation,
        updated_by = excluded.updated_by,
        updated_at = now();

    insert into public.kaisa_org_staff_permission_grants(
      organization_id, user_id, permission_key, granted_by
    )
    select i.organization_id, auth.uid(), permission_key, i.invited_by
    from unnest(i.proposed_permissions) as requested(permission_key)
    on conflict (organization_id, user_id, permission_key) do update
    set granted_by = excluded.granted_by, granted_at = now();
  end if;

  update public.kaisa_org_staff_invitations
  set status = 'approved', responded_at = now()
  where id = i.id;
  return 'approved';
end;
$$;

create or replace function public.kaisa_admin_event_schedule(p_organization_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.kaisa_org_has_permission(p_organization_id, 'events.view') then
    raise exception 'KAISA_ORG_PERMISSION_REQUIRED';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'event_id', e.id, 'title', e.title, 'starts_at', e.starts_at,
      'ends_at', e.ends_at, 'location', e.location, 'category', e.category,
      'status', e.status, 'capacity', e.capacity,
      'registered', (select count(*) from public.kaisa_event_registrations r
        where r.event_id = e.id and r.status in ('registered', 'attended')),
      'present', (select count(*) from public.kaisa_event_attendance a
        where a.event_id = e.id),
      'completed', (select count(*) from public.kaisa_event_attendance a
        where a.event_id = e.id and a.checked_out_at is not null)
    ) order by e.starts_at asc)
    from public.kaisa_events e
    where exists (
      select 1 from public.kaisa_event_checkin_sessions s
      where s.event_id = e.id and s.organization_id = p_organization_id
    )
  ), '[]'::jsonb);
end;
$$;

create or replace function public.kaisa_admin_overview(p_organization_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_result jsonb;
begin
  if not public.kaisa_org_has_permission(p_organization_id, 'reports.view') then
    raise exception 'KAISA_ORG_PERMISSION_REQUIRED';
  end if;
  select jsonb_build_object(
    'approved_members', (select count(*) from public.kaisa_organization_memberships m
      where m.organization_id = p_organization_id and m.status = 'approved'),
    'pending_members', (select count(*) from public.kaisa_organization_memberships m
      where m.organization_id = p_organization_id and m.status = 'pending'),
    'officers', (select count(*) from public.kaisa_organization_memberships m
      where m.organization_id = p_organization_id and m.status = 'approved'
        and m.role in ('Admin', 'Officer')),
    'events', (select count(*) from public.kaisa_event_checkin_sessions s
      where s.organization_id = p_organization_id),
    'registrations', (select count(*) from public.kaisa_event_registrations r
      join public.kaisa_event_checkin_sessions s on s.event_id = r.event_id
      where s.organization_id = p_organization_id and r.status in ('registered', 'attended')),
    'checked_in', (select count(*) from public.kaisa_event_attendance a
      join public.kaisa_event_checkin_sessions s on s.event_id = a.event_id
      where s.organization_id = p_organization_id),
    'checked_out', (select count(*) from public.kaisa_event_attendance a
      join public.kaisa_event_checkin_sessions s on s.event_id = a.event_id
      where s.organization_id = p_organization_id and a.checked_out_at is not null),
    'event_summary', coalesce((
      select jsonb_agg(jsonb_build_object(
        'event_id', e.id, 'event', e.title, 'starts_at', e.starts_at,
        'registered', (select count(*) from public.kaisa_event_registrations r
          where r.event_id = e.id and r.status in ('registered', 'attended')),
        'present', (select count(*) from public.kaisa_event_attendance a
          where a.event_id = e.id),
        'future', (select count(*) from public.kaisa_event_checkin_sessions s
          where s.event_id = e.id and s.opens_at > now()),
        'completed', (select count(*) from public.kaisa_event_attendance a
          where a.event_id = e.id and a.checked_out_at is not null)
      ) order by e.starts_at desc)
      from public.kaisa_event_checkin_sessions s
      join public.kaisa_events e on e.id = s.event_id
      where s.organization_id = p_organization_id
    ), '[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$$;

create or replace function public.kaisa_admin_attendance_report(
  p_organization_id uuid,
  p_event_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.kaisa_org_has_permission(p_organization_id, 'reports.export') then
    raise exception 'KAISA_ORG_PERMISSION_REQUIRED';
  end if;
  if not exists (
    select 1 from public.kaisa_event_checkin_sessions s
    where s.organization_id = p_organization_id and s.event_id = p_event_id
  ) then raise exception 'KAISA_EVENT_NOT_ASSIGNED_TO_ORGANIZATION'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'resident_id', r.user_id,
      'name', trim(concat_ws(' ', p.first_name, p.last_name)),
      'registration_status', r.status,
      'checked_in_at', a.checked_in_at,
      'checked_out_at', a.checked_out_at
    ) order by p.last_name, p.first_name)
    from public.kaisa_event_registrations r
    left join public.resident_profiles p on p.user_id = r.user_id
    left join public.kaisa_event_attendance a
      on a.event_id = r.event_id and a.user_id = r.user_id
    where r.event_id = p_event_id and r.status in ('registered', 'attended')
  ), '[]'::jsonb);
end;
$$;

create or replace function public.kaisa_can_scan_event(p_event_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() is not null and exists (
    select 1
    from public.kaisa_event_checkin_sessions s
    where s.event_id = p_event_id and s.active
      and (
        exists (
          select 1 from public.kaisa_entitlements en
          where en.user_id = auth.uid() and en.is_super_admin = true
        )
        or public.kaisa_org_has_permission(s.organization_id, 'attendance.scan')
      )
  );
$$;

create or replace function public.kaisa_org_admin_profile_get(p_organization_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_row jsonb;
begin
  if not public.kaisa_org_has_permission(p_organization_id, 'organization.edit_profile') then
    raise exception 'KAISA_ORG_PERMISSION_REQUIRED';
  end if;
  select jsonb_build_object(
    'id', o.id, 'name', o.name, 'category', o.category,
    'description', o.description, 'mission', o.mission, 'location', o.location,
    'contact_email', o.contact_email, 'status', o.status
  ) into v_row
  from public.kaisa_organizations o where o.id = p_organization_id;
  if v_row is null then raise exception 'KAISA_ORGANIZATION_NOT_FOUND'; end if;
  return v_row;
end;
$$;

create or replace function public.kaisa_org_admin_profile_update(
  p_organization_id uuid,
  p_description text,
  p_mission text,
  p_location text,
  p_contact_email text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_email text := nullif(btrim(coalesce(p_contact_email, '')), '');
begin
  if not public.kaisa_org_has_permission(p_organization_id, 'organization.edit_profile') then
    raise exception 'KAISA_ORG_PERMISSION_REQUIRED';
  end if;
  if char_length(coalesce(p_description, '')) > 2000
    or char_length(coalesce(p_mission, '')) > 2000
    or char_length(coalesce(p_location, '')) > 250
    or char_length(coalesce(p_contact_email, '')) > 254 then
    raise exception 'KAISA_PROFILE_VALUE_TOO_LONG';
  end if;
  if v_email is not null
    and v_email !~* '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception 'KAISA_INVALID_CONTACT_EMAIL';
  end if;
  update public.kaisa_organizations
  set description = btrim(coalesce(p_description, '')),
      mission = btrim(coalesce(p_mission, '')),
      location = nullif(btrim(coalesce(p_location, '')), ''),
      contact_email = v_email,
      updated_at = now()
  where id = p_organization_id;
  return public.kaisa_org_admin_profile_get(p_organization_id);
end;
$$;

revoke all on function public.kaisa_org_has_permission(uuid, text),
  public.kaisa_org_staff_access_context(uuid, text[]),
  public.kaisa_org_admin_staff_workspace(uuid),
  public.kaisa_org_staff_invitation_audit(),
  public.kaisa_org_admin_invite_staff(uuid, uuid, text, text, text[], text),
  public.kaisa_org_admin_resend_staff_invite(uuid),
  public.kaisa_org_admin_cancel_staff_invite(uuid),
  public.kaisa_org_admin_update_staff_permissions(uuid, uuid, text, text[]),
  public.kaisa_org_admin_revoke_staff(uuid, uuid),
  public.kaisa_my_staff_invitations(),
  public.kaisa_org_respond_staff_invite(uuid, boolean)
  from public, anon;
grant execute on function public.kaisa_org_has_permission(uuid, text),
  public.kaisa_org_staff_access_context(uuid, text[]),
  public.kaisa_org_admin_staff_workspace(uuid),
  public.kaisa_org_admin_invite_staff(uuid, uuid, text, text, text[], text),
  public.kaisa_org_admin_resend_staff_invite(uuid),
  public.kaisa_org_admin_cancel_staff_invite(uuid),
  public.kaisa_org_admin_update_staff_permissions(uuid, uuid, text, text[]),
  public.kaisa_org_admin_revoke_staff(uuid, uuid),
  public.kaisa_my_staff_invitations(),
  public.kaisa_org_respond_staff_invite(uuid, boolean)
  to authenticated;

revoke all on function public.kaisa_admin_event_schedule(uuid),
  public.kaisa_admin_overview(uuid),
  public.kaisa_admin_attendance_report(uuid, uuid),
  public.kaisa_can_scan_event(uuid),
  public.kaisa_org_admin_profile_get(uuid),
  public.kaisa_org_admin_profile_update(uuid, text, text, text, text)
  from public, anon;
grant execute on function public.kaisa_admin_event_schedule(uuid),
  public.kaisa_admin_overview(uuid),
  public.kaisa_admin_attendance_report(uuid, uuid),
  public.kaisa_can_scan_event(uuid),
  public.kaisa_org_admin_profile_get(uuid),
  public.kaisa_org_admin_profile_update(uuid, text, text, text, text)
  to authenticated;
