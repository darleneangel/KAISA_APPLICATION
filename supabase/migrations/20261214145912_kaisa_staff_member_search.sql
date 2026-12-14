-- Include approved members even when the resident profile row has not been created.
create or replace function public.kaisa_org_invite_search(
  p_organization_id uuid, p_query text
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_query text := btrim(regexp_replace(lower(coalesce(p_query, '')), '[[:space:]]+', ' ', 'g'));
  v_terms text[] := string_to_array(v_query, ' ');
  v_email_search boolean := strpos(v_query, '@') > 0;
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'KAISA_ADMIN_REQUIRED';
  end if;
  if char_length(v_query) not between 3 and 254 then
    return '[]'::jsonb;
  end if;

  return coalesce((
    with matched as (
      select u.id as user_id, profile.avatar_path,
        profile.user_id is not null as has_profile,
        resident.profile_name,
        case when membership.user_id is not null then u.email::text end as member_email,
        membership.role as member_role,
        lower(btrim(u.email)) = v_query as exact_email,
        coalesce(public.kaisa_is_tier2(u.id), false) as tier2
      from auth.users u
      left join public.resident_profiles profile on profile.user_id = u.id
      left join public.kaisa_organization_memberships membership
        on membership.user_id = u.id and membership.organization_id = p_organization_id
        and membership.status = 'approved'
      cross join lateral (select coalesce(
        nullif(btrim(concat_ws(' ', profile.first_name, profile.last_name)), ''),
        nullif(btrim(profile.full_name), '')
      ) as profile_name) resident
      where u.deleted_at is null
        and (
          lower(btrim(u.email)) = v_query
          or (membership.user_id is not null and strpos(lower(u.email), v_query) > 0)
          or (not v_email_search and resident.profile_name is not null and not exists (
            select 1 from unnest(v_terms) term
            where strpos(lower(resident.profile_name), term) = 0
          ))
        )
    ), visible as (
      select user_id, avatar_path, profile_name, member_role, member_email, exact_email,
        case
          when user_id = auth.uid() then 'Your account'
          when member_role in ('Officer', 'Admin') then 'Already on staff'
          when not tier2 then 'Tier 2 verification required'
          when exists (
            select 1 from public.kaisa_org_staff_invitations i
            where i.organization_id = p_organization_id and i.invited_user_id = matched.user_id
              and (i.status = 'pending_superadmin' or (i.status = 'pending' and i.expires_at > now()))
          ) then 'Invitation already open'
        end as blocked_reason
      from matched
      where member_role is not null or (
        tier2 and user_id <> auth.uid() and has_profile
      )
    ), results as (
      select * from visible where member_role is not null
      union all
      (select * from visible where member_role is null
       order by exact_email desc nulls last, profile_name asc nulls last, user_id limit 20)
    )
    select jsonb_agg(jsonb_build_object(
      'user_id', user_id,
      'full_name', coalesce(profile_name,
        case when member_role is null then 'KAISA resident' else 'KAISA member' end),
      'avatar_path', avatar_path,
      'member_email', member_email,
      'is_member', member_role is not null,
      'can_invite', blocked_reason is null,
      'blocked_reason', blocked_reason
    ) order by exact_email desc nulls last, (member_role is not null) desc,
      profile_name asc nulls last, member_email asc nulls last, user_id)
    from results
  ), '[]'::jsonb);
end;
$$;

revoke all on function public.kaisa_org_invite_search(uuid, text) from public, anon;
grant execute on function public.kaisa_org_invite_search(uuid, text) to authenticated;
