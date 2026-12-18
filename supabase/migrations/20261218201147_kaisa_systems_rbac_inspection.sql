begin;

-- Compare reviewed RPC bodies with the deployed catalog. A changed function
-- requires review instead of continuing to display an old authorization claim.
create function kaisa_systems_private.rbac_evidence(p_signature text,p_hash text)
returns boolean language sql stable set search_path=''
as $$
 select coalesce((select md5(replace(p.prosrc,chr(13),''))=p_hash
 from pg_proc p where p.oid=to_regprocedure(p_signature)),false);
$$;
revoke all on function kaisa_systems_private.rbac_evidence(text,text) from public,anon,authenticated;

create function kaisa_systems_private.inspect_roles()
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare
  overview jsonb;
  findings jsonb;
  matrix jsonb;
begin
  -- Existing role_overview validates trusted Auth metadata and the session.
  overview := kaisa_systems_private.role_overview();
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',u.id,'account',coalesce(nullif(btrim(r.full_name),''),nullif(btrim(u.raw_user_meta_data->>'full_name'),'')),
    'email',case when strpos(u.email,'@')>1 then left(u.email,1)||'***@'||split_part(u.email,'@',2) end,
    'role_key',u.raw_app_meta_data->>'kaisa_lgu_role',
    'administrator_flag',u.raw_app_meta_data->'is_super_admin'='true'::jsonb,
    'issue',case when u.raw_app_meta_data->'is_super_admin'='true'::jsonb
      then 'Administrator flag has no recognized LGU role'
      else 'LGU role is present without the administrator flag' end
  ) order by u.id),'[]'::jsonb) into findings
  from auth.users u left join public.resident_profiles r on r.user_id=u.id
  where u.deleted_at is null and (
    (u.raw_app_meta_data->'is_super_admin'='true'::jsonb and
      coalesce(u.raw_app_meta_data->>'kaisa_lgu_role','') not in ('lgu_it_admin','lgu_verification_admin','lgu_operations_admin'))
    or (u.raw_app_meta_data->>'kaisa_lgu_role' in ('lgu_it_admin','lgu_verification_admin','lgu_operations_admin')
      and u.raw_app_meta_data->'is_super_admin' is distinct from 'true'::jsonb)
  );

  with evidence(label,role_key,rpc,note,verified) as (values
    ('Community audit records','lgu_verification_admin','public.kaisa_community_audit_logs(integer,text,text,integer)',
      'Current Community Affairs assignment and unrestricted account are required.',
      kaisa_systems_private.rbac_evidence('public.kaisa_community_audit_logs(integer,text,text,integer)','6d9af78276c025eec23289a76ed8ff03')
      and kaisa_systems_private.rbac_evidence('kaisa_monitoring_private.community_audit_feed(integer,text,text,integer)','d544e03832eca9d8824c5d4452a25c85')
      and kaisa_systems_private.rbac_evidence('kaisa_monitoring_private.require_community_assignments()','3c55a29103bda3dcb2e78cadb8722088')),
    ('Official announcements register','lgu_operations_admin','public.kaisa_operations_announcements_list()',
      'Operations assignment is required for the administrative register. Publishing is separately authorized.',
      kaisa_systems_private.rbac_evidence('public.kaisa_operations_announcements_list()','d5a570e806bb1f24e5013499b68b5b8f')
      and kaisa_systems_private.rbac_evidence('kaisa_monitoring_private.list_lgu_announcements()','20e0ff85e52a9037122c0da8502972e4')
      and kaisa_systems_private.rbac_evidence('kaisa_monitoring_private.require_operations_moderation()','e063fb193a6971a4d86881a6b729489f')),
    ('Role assignments overview','lgu_it_admin','public.kaisa_systems_roles_permissions()',
      'Systems assignment and a matching, current Auth session are required.',
      kaisa_systems_private.rbac_evidence('kaisa_systems_private.role_overview()','b95867f11a189132d54278556be225d7'))
  )
  select jsonb_agg(jsonb_build_object(
    'label',e.label,'role_key',e.role_key,'source',e.rpc,'note',e.note,
    'verified', e.verified and coalesce(has_function_privilege('authenticated',to_regprocedure(e.rpc),'EXECUTE'),false)
  ) order by e.label) into matrix from evidence e;
  return overview || jsonb_build_object(
    'inconsistencies',findings,'permission_matrix',matrix,
    'scoped_evidence',jsonb_build_array(
      jsonb_build_object(
        'label','Organization officer permission checks',
        'note','The officer branch requires an approved Officer membership and a matching grant for the same organization and permission key.',
        'source','public.kaisa_org_has_permission(uuid,text)',
        'verified',kaisa_systems_private.rbac_evidence('public.kaisa_org_has_permission(uuid,text)','63321cbf9fc06112ee212d0a016dea39')
      ),
      jsonb_build_object(
        'label','Resident profile self-read policy',
        'note','The reviewed SELECT policy matches the authenticated account to its own profile. Additional policies and account restrictions can apply.',
        'source','public.resident_profiles · resident select own',
        'verified',exists(
          select 1 from pg_policies p join pg_class c on c.oid='public.resident_profiles'::regclass
          where c.relrowsecurity and p.schemaname='public' and p.tablename='resident_profiles'
            and p.policyname='resident select own' and p.cmd='SELECT'
            and regexp_replace(p.qual,'[[:space:]]','','g')='((SELECTauth.uid()ASuid)=user_id)'
            and ('authenticated'=any(p.roles) or 'public'=any(p.roles))
            and has_table_privilege('authenticated',c.oid,'SELECT')
        )
      )
    )
  );
end;
$$;
revoke all on function kaisa_systems_private.inspect_roles() from public,anon,authenticated;
grant execute on function kaisa_systems_private.inspect_roles() to authenticated;
create or replace function public.kaisa_systems_roles_permissions()
returns jsonb language sql stable security invoker set search_path=''
as $$ select kaisa_systems_private.inspect_roles(); $$;
revoke all on function public.kaisa_systems_roles_permissions() from public,anon,authenticated;
grant execute on function public.kaisa_systems_roles_permissions() to authenticated;
notify pgrst, 'reload schema';
commit;
