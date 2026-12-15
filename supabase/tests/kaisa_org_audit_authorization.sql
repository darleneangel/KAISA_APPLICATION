-- Run only against a disposable/staging database after the revised migration.
-- Replace each all-zero UUID with a real test-user UUID and organization UUID.
-- The Admin and Officer cases must share an organization; the Officer needs
-- at least one current grant for the snapshot immutability assertion.
-- The transaction rolls back its fixture audit rows and export audit entries.
begin;

create temporary table audit_authorization_cases (
  case_name text primary key,
  user_id uuid not null,
  organization_id uuid not null,
  expected_access boolean not null,
  seed_id bigint
) on commit drop;

create temporary table audit_permission_snapshot (
  audit_id bigint not null,
  actor_user_id uuid not null,
  organization_id uuid not null,
  actor_role text,
  actor_permissions text[],
  actor_permissions_recorded boolean not null,
  permissions_before_change text[] not null
) on commit drop;

insert into audit_authorization_cases
  (case_name, user_id, organization_id, expected_access)
values
  ('tier2_org_admin', '00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000000', true),
  ('org_admin_without_tier2', '00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000000', false),
  ('tier2_officer', '00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000000', false),
  ('tier2_regular_member', '00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000000', false),
  ('tier2_unauthorized_resident', '00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000000', false),
  ('tier2_lgu_admin', '00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000000', false),
  ('tier2_admin_cross_organization', '00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000000', false);

do $$
declare
  v_case record;
  v_seed_id bigint;
begin
  if exists (
    select 1
    from audit_authorization_cases
    where user_id = '00000000-0000-0000-0000-000000000000'
       or organization_id = '00000000-0000-0000-0000-000000000000'
  ) then
    raise exception 'Replace all zero UUID test fixtures before running this test';
  end if;

  for v_case in select * from audit_authorization_cases loop
    insert into public.kaisa_org_audit_events (
      organization_id, actor_name, action, module, subject
    )
    values (
      v_case.organization_id,
      'Authorization test fixture',
      'Test',
      'Audit authorization',
      v_case.case_name
    )
    returning id into v_seed_id;

    update audit_authorization_cases
    set seed_id = v_seed_id
    where case_name = v_case.case_name;
  end loop;
end;
$$;

grant select on audit_authorization_cases to authenticated;
grant select on audit_authorization_cases to service_role;
set local role authenticated;

do $$
declare
  v_case record;
  v_allowed boolean;
  v_visible boolean;
  v_rows bigint;
begin
  for v_case in select * from audit_authorization_cases loop
    perform pg_catalog.set_config(
      'request.jwt.claims',
      pg_catalog.jsonb_build_object(
        'sub', v_case.user_id::text,
        'role', 'authenticated'
      )::text,
      true
    );
    perform pg_catalog.set_config(
      'request.jwt.claim.sub',
      v_case.user_id::text,
      true
    );
    perform pg_catalog.set_config(
      'request.jwt.claim.role',
      'authenticated',
      true
    );

    begin
      perform public.kaisa_org_audit_feed(
        p_organization_id => v_case.organization_id,
        p_facets => false
      );
      v_allowed := true;
    exception
      when insufficient_privilege then
        v_allowed := false;
    end;

    if v_allowed is distinct from v_case.expected_access then
      raise exception 'Feed authorization mismatch for case %', v_case.case_name;
    end if;

    select exists (
      select 1
      from public.kaisa_org_audit_events e
      where e.id = v_case.seed_id
    )
    into v_visible;
    if v_visible is distinct from v_case.expected_access then
      raise exception 'RLS policy mismatch for case %', v_case.case_name;
    end if;

    begin
      insert into public.kaisa_org_audit_events (
        organization_id, actor_name, action, module, subject
      )
      values (
        v_case.organization_id,
        'Unauthorized fixture',
        'Forged',
        'Authorization test',
        v_case.case_name
      );
      raise exception 'Unexpected audit INSERT permission for case %',
        v_case.case_name;
    exception
      when insufficient_privilege then
        null;
    end;

    begin
      update public.kaisa_org_audit_events
      set subject = 'Tampered'
      where id = v_case.seed_id;
      get diagnostics v_rows = row_count;
    exception
      when insufficient_privilege then
        v_rows := 0;
    end;
    if v_rows <> 0 then
      raise exception 'Unexpected audit UPDATE permission for case %',
        v_case.case_name;
    end if;

    begin
      delete from public.kaisa_org_audit_events
      where id = v_case.seed_id;
      get diagnostics v_rows = row_count;
    exception
      when insufficient_privilege then
        v_rows := 0;
    end;
    if v_rows <> 0 then
      raise exception 'Unexpected audit DELETE permission for case %',
        v_case.case_name;
    end if;

    begin
      perform public.kaisa_org_record_audit_export(v_case.organization_id);
      v_allowed := true;
    exception
      when insufficient_privilege then
        v_allowed := false;
    end;

    if v_allowed is distinct from v_case.expected_access then
      raise exception 'Export authorization mismatch for case %', v_case.case_name;
    end if;
  end loop;

  begin
    perform kaisa_monitoring_private.write_org_audit(
      (select organization_id from audit_authorization_cases limit 1),
      auth.uid(),
      'Forged',
      'Authorization test',
      'Direct writer invocation'
    );
    raise exception 'Authenticated role unexpectedly executed the private writer';
  exception
    when insufficient_privilege then
      null;
  end;
end;
$$;

reset role;
set local role service_role;
select pg_catalog.set_config(
  'request.jwt.claims',
  '{"role":"service_role"}',
  true
);
select pg_catalog.set_config(
  'request.jwt.claim.role',
  'service_role',
  true
);

insert into public.kaisa_org_staff_audit_logs (
  organization_id,
  actor_id,
  action,
  details
)
select officer.organization_id,
  officer.user_id,
  'permission_snapshot_probe',
  '{"source":"authorization test"}'::jsonb
from audit_authorization_cases officer
join audit_authorization_cases admin
  on admin.case_name = 'tier2_org_admin'
 and admin.organization_id = officer.organization_id
where officer.case_name = 'tier2_officer'
  and exists (
    select 1
    from public.kaisa_org_staff_permission_grants g
    where g.organization_id = officer.organization_id
      and g.user_id = officer.user_id
  );

insert into audit_permission_snapshot (
  audit_id,
  actor_user_id,
  organization_id,
  actor_role,
  actor_permissions,
  actor_permissions_recorded,
  permissions_before_change
)
select e.id,
  e.actor_user_id,
  e.organization_id,
  e.actor_role,
  e.actor_permissions,
  e.actor_permissions_recorded,
  e.actor_permissions
from public.kaisa_org_audit_events e
join audit_authorization_cases officer
  on officer.case_name = 'tier2_officer'
 and officer.organization_id = e.organization_id
 and officer.user_id = e.actor_user_id
where e.action = 'Permission Snapshot Probe'
order by e.id desc
limit 1;

reset role;
set local role authenticated;
select pg_catalog.set_config(
  'request.jwt.claims',
  pg_catalog.jsonb_build_object(
    'sub',
    (select user_id::text
     from audit_authorization_cases
     where case_name = 'tier2_org_admin'),
    'role',
    'authenticated'
  )::text,
  true
);
select pg_catalog.set_config(
  'request.jwt.claim.sub',
  (select user_id::text
   from audit_authorization_cases
   where case_name = 'tier2_org_admin'),
  true
);
select pg_catalog.set_config(
  'request.jwt.claim.role',
  'authenticated',
  true
);

select public.kaisa_org_admin_update_staff_permissions(
  admin.organization_id,
  officer.user_id,
  'Officer',
  array[]::text[]
)
from audit_authorization_cases admin
join audit_authorization_cases officer
  on officer.case_name = 'tier2_officer'
 and officer.organization_id = admin.organization_id
where admin.case_name = 'tier2_org_admin';

reset role;

do $$
declare
  v_snapshot audit_permission_snapshot%rowtype;
  v_permissions_after text[];
begin
  select *
  into v_snapshot
  from audit_permission_snapshot;

  if not found then
    raise exception 'No officer permission snapshot was captured';
  end if;
  if cardinality(v_snapshot.permissions_before_change) = 0 then
    raise exception 'Officer fixture must begin with at least one permission';
  end if;

  select coalesce(
    array_agg(g.permission_key order by g.permission_key),
    array[]::text[]
  )
  into v_permissions_after
  from public.kaisa_org_staff_permission_grants g
  where g.organization_id = v_snapshot.organization_id
    and g.user_id = v_snapshot.actor_user_id;

  if cardinality(v_permissions_after) <> 0 then
    raise exception 'Officer permission fixture was not changed';
  end if;
  if v_snapshot.actor_role is distinct from 'Officer'
    or v_snapshot.actor_permissions is distinct from v_snapshot.permissions_before_change
    or not v_snapshot.actor_permissions_recorded then
    raise exception 'Historical audit snapshot changed after RBAC update';
  end if;

  if not exists (
    select 1
    from public.kaisa_org_audit_events e
    where e.id = v_snapshot.audit_id
      and e.actor_user_id = v_snapshot.actor_user_id
      and e.actor_role = v_snapshot.actor_role
      and e.actor_permissions = v_snapshot.permissions_before_change
      and e.actor_permissions_recorded
  ) then
    raise exception 'Stored audit snapshot did not remain unchanged';
  end if;
end;
$$;

rollback;
