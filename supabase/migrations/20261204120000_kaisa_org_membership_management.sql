-- Organization-scoped membership review for organization administrators.
-- Residents retain their existing RPC-only membership write path.

create or replace function public.kaisa_org_admin_memberships(
  p_organization_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_result jsonb;
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'KAISA_ADMIN_REQUIRED';
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', m.id,
        'organization_id', m.organization_id,
        'resident_id', m.user_id,
        'resident_name', coalesce(
          nullif(trim(concat_ws(' ', p.first_name, p.last_name)), ''),
          nullif(p.full_name, ''),
          'KAISA resident'
        ),
        'resident_email', coalesce(u.email, ''),
        'requested_at', m.requested_at,
        'status', m.status,
        'reviewed_at', m.reviewed_at
      )
      order by m.requested_at desc, m.id
    ),
    '[]'::jsonb
  )
  into v_result
  from public.kaisa_organization_memberships m
  join auth.users u on u.id = m.user_id
  left join public.resident_profiles p on p.user_id = m.user_id
  where m.organization_id = p_organization_id;

  return v_result;
end;
$$;

create or replace function public.kaisa_org_admin_review_membership(
  p_membership_id uuid,
  p_organization_id uuid,
  p_decision text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_membership public.kaisa_organization_memberships%rowtype;
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'KAISA_ADMIN_REQUIRED';
  end if;
  if p_decision is null or p_decision not in ('approved', 'rejected') then
    raise exception 'KAISA_INVALID_MEMBERSHIP_DECISION';
  end if;

  select *
  into v_membership
  from public.kaisa_organization_memberships
  where id = p_membership_id
    and organization_id = p_organization_id
  for update;

  if not found then
    raise exception 'KAISA_MEMBERSHIP_NOT_FOUND';
  end if;
  if v_membership.status <> 'pending' then
    raise exception 'KAISA_MEMBERSHIP_NOT_PENDING';
  end if;

  update public.kaisa_organization_memberships
  set status = p_decision,
      role = 'Member',
      reviewed_at = now(),
      reviewed_by = auth.uid()
  where id = p_membership_id
    and organization_id = p_organization_id;
end;
$$;

revoke all on function public.kaisa_org_admin_memberships(uuid),
  public.kaisa_org_admin_review_membership(uuid, uuid, text)
  from public, anon;
grant execute on function public.kaisa_org_admin_memberships(uuid),
  public.kaisa_org_admin_review_membership(uuid, uuid, text)
  to authenticated;
