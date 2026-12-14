-- Keep the existing membership row as the source of truth for both portals.
begin;

alter table public.kaisa_organization_memberships
  add column intake_id uuid not null default gen_random_uuid() unique,
  add column application_statement text not null default '' check (char_length(application_statement) <= 2000),
  add column application_skills text not null default '' check (char_length(application_skills) <= 300),
  add column intake_note text not null default '' check (char_length(intake_note) <= 1000),
  add column intake_file_required boolean not null default false,
  add column intake_document_label text not null default '' check (char_length(intake_document_label) <= 120),
  add column intake_form_url text,
  add column intake_form_confirmed boolean not null default false;

create table public.kaisa_org_membership_requirements (
  organization_id uuid primary key references public.kaisa_organizations(id) on delete cascade,
  note text not null check (char_length(note) <= 1000),
  file_required boolean not null default false,
  document_label text not null default '' check (char_length(document_label) <= 120),
  form_url text
);
alter table public.kaisa_org_membership_requirements enable row level security;
revoke all on public.kaisa_org_membership_requirements from public, anon, authenticated;
grant select on public.kaisa_org_membership_requirements to authenticated;
create policy kaisa_membership_requirements_read on public.kaisa_org_membership_requirements
  for select to authenticated using (
    public.kaisa_admin_is_allowed(organization_id) or exists (
      select 1 from public.kaisa_organizations o
      where o.id = organization_id and o.status = 'published'
    )
  );

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('kaisa-membership-documents', 'kaisa-membership-documents', false, 5242880,
        array['application/pdf', 'image/jpeg', 'image/png']);

create function public.kaisa_membership_document_allowed(p_name text, p_write boolean)
returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and case
    when p_name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/supporting-document\.(pdf|jpg|png)$' then exists (
      select 1 from public.kaisa_organization_memberships m
      where m.intake_id = (split_part(p_name, '/', 1))::uuid and (
        (p_write and m.user_id = (select auth.uid()) and m.status = 'pending' and m.intake_file_required)
        or (not p_write and (m.user_id = (select auth.uid()) or public.kaisa_admin_is_allowed(m.organization_id)))
      )
    ) else false end;
$$;
revoke all on function public.kaisa_membership_document_allowed(text, boolean) from public, anon;
grant execute on function public.kaisa_membership_document_allowed(text, boolean) to authenticated;

create policy kaisa_membership_documents_read on storage.objects for select to authenticated
  using (bucket_id = 'kaisa-membership-documents' and public.kaisa_membership_document_allowed(name, false));
create policy kaisa_membership_documents_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'kaisa-membership-documents' and public.kaisa_membership_document_allowed(name, true));

create function public.kaisa_membership_document_names(p_intake_id uuid)
returns jsonb language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(o.name order by o.name), '[]'::jsonb)
  from storage.objects o
  where o.bucket_id = 'kaisa-membership-documents'
    and o.name in (p_intake_id::text || '/supporting-document.pdf',
                   p_intake_id::text || '/supporting-document.jpg',
                   p_intake_id::text || '/supporting-document.png');
$$;
revoke all on function public.kaisa_membership_document_names(uuid) from public, anon, authenticated;

create function public.kaisa_join_organization(
  p_organization_id uuid, p_statement text, p_skills text
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_requirements public.kaisa_org_membership_requirements%rowtype;
begin
  if v_uid is null then raise exception 'KAISA_LOGIN_REQUIRED'; end if;
  if not public.kaisa_is_tier2(v_uid) then raise exception 'KAISA_TIER2_REQUIRED'; end if;
  if not exists (select 1 from public.kaisa_organizations
                 where id = p_organization_id and status = 'published') then
    raise exception 'KAISA_ORGANIZATION_UNAVAILABLE';
  end if;
  select * into v_requirements from public.kaisa_org_membership_requirements
    where organization_id = p_organization_id;
  insert into public.kaisa_organization_memberships as membership (
    organization_id, user_id, application_statement, application_skills,
    intake_note, intake_file_required, intake_document_label, intake_form_url
  ) values (
    p_organization_id, v_uid, btrim(coalesce(p_statement, '')), btrim(coalesce(p_skills, '')),
    coalesce(v_requirements.note, ''), coalesce(v_requirements.file_required, false),
    coalesce(v_requirements.document_label, ''), v_requirements.form_url
  )
  on conflict (organization_id, user_id) do update set
    role = 'Member', status = 'pending', requested_at = now(), reviewed_at = null, reviewed_by = null,
    intake_id = gen_random_uuid(), application_statement = excluded.application_statement,
    application_skills = excluded.application_skills, intake_note = excluded.intake_note,
    intake_file_required = excluded.intake_file_required,
    intake_document_label = excluded.intake_document_label, intake_form_url = excluded.intake_form_url,
    intake_form_confirmed = false
  where membership.status in ('rejected', 'withdrawn');
  if not found then raise exception 'KAISA_MEMBERSHIP_EXISTS'; end if;
end;
$$;

create or replace function public.kaisa_join_organization(p_organization_id uuid)
returns void language sql security definer set search_path = '' as $$
  select public.kaisa_join_organization(p_organization_id, '', '');
$$;

create function public.kaisa_org_admin_set_membership_requirements(
  p_organization_id uuid, p_membership_id uuid, p_intake_id uuid,
  p_note text, p_file_required boolean, p_form_url text, p_document_label text
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_form text := nullif(btrim(p_form_url), '');
  v_note text := btrim(coalesce(p_note, ''));
  v_label text := case when p_file_required then btrim(coalesce(p_document_label, '')) else '' end;
  v_resident uuid;
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'KAISA_ADMIN_REQUIRED';
  end if;
  if char_length(v_note) > 1000 or p_file_required is null or
    (p_file_required and char_length(v_label) not between 1 and 120) or
    (v_form is not null and (char_length(v_form) > 500 or
      v_form !~ '^https://(forms\.gle/[A-Za-z0-9_-]+|docs\.google\.com/forms/d/(e/)?[A-Za-z0-9_-]+/viewform)(\?[A-Za-z0-9_=&%.-]+)?$')) then
    raise exception 'KAISA_INVALID_MEMBERSHIP_REQUIREMENTS';
  end if;
  if p_membership_id is null then
    insert into public.kaisa_org_membership_requirements (organization_id, note, file_required, form_url, document_label)
    values (p_organization_id, v_note, p_file_required, v_form, v_label)
    on conflict (organization_id) do update set note = excluded.note,
      file_required = excluded.file_required, form_url = excluded.form_url,
      document_label = excluded.document_label;
    return;
  end if;
  update public.kaisa_organization_memberships
  set intake_note = v_note, intake_file_required = p_file_required,
      intake_document_label = v_label,
      intake_id = case
        when p_file_required and (not intake_file_required or intake_document_label <> v_label)
        then gen_random_uuid() else intake_id end,
      intake_form_confirmed = intake_form_confirmed and intake_form_url is not distinct from v_form,
      intake_form_url = v_form
  where organization_id = p_organization_id and id = p_membership_id
    and intake_id = p_intake_id and status = 'pending'
    and (intake_note, intake_file_required, intake_form_url, intake_document_label)
        is distinct from (v_note, p_file_required, v_form, v_label)
  returning user_id into v_resident;
  if found then
    insert into public.kaisa_notifications (recipient_id, kind, title, body, target_path)
    values (v_resident, 'organization', 'Membership application requirements updated',
            'Open your application to view the latest instructions.',
            '/resident/organization-details?organization=' || p_organization_id::text);
  elsif not exists (select 1 from public.kaisa_organization_memberships
                    where organization_id = p_organization_id and id = p_membership_id
                      and intake_id = p_intake_id and status = 'pending') then
    raise exception 'KAISA_MEMBERSHIP_NOT_PENDING';
  end if;
end;
$$;

create function public.kaisa_resident_membership_intake(p_organization_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('intake_id', m.intake_id, 'note', m.intake_note,
    'file_required', m.intake_file_required, 'document_label', m.intake_document_label,
    'form_url', m.intake_form_url,
    'form_confirmed', m.intake_form_confirmed,
    'documents', public.kaisa_membership_document_names(m.intake_id))
  from public.kaisa_organization_memberships m
  where m.organization_id = p_organization_id and m.user_id = (select auth.uid())
    and m.status = 'pending';
$$;

create function public.kaisa_confirm_membership_form(p_intake_id uuid, p_form_url text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.kaisa_organization_memberships set intake_form_confirmed = true
  where intake_id = p_intake_id and user_id = auth.uid() and status = 'pending'
    and intake_form_url = p_form_url and p_form_url is not null;
  if not found then raise exception 'KAISA_MEMBERSHIP_FORM_CHANGED'; end if;
end;
$$;

create function public.kaisa_org_admin_membership_intake(p_organization_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'KAISA_ADMIN_REQUIRED';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('membership_id', m.id, 'intake_id', m.intake_id,
      'note', m.intake_note, 'file_required', m.intake_file_required,
      'document_label', m.intake_document_label, 'form_url', m.intake_form_url,
      'form_confirmed', m.intake_form_confirmed, 'statement', m.application_statement,
      'skills', m.application_skills, 'barangay', p.barangay, 'tier2', public.kaisa_is_tier2(m.user_id),
      'documents', public.kaisa_membership_document_names(m.intake_id)))
    from public.kaisa_organization_memberships m
    left join public.resident_profiles p on p.user_id = m.user_id
    where m.organization_id = p_organization_id
  ), '[]'::jsonb);
end;
$$;

create function public.kaisa_org_admin_review_membership(
  p_membership_id uuid, p_organization_id uuid, p_decision text, p_intake_id uuid
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_membership public.kaisa_organization_memberships%rowtype;
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'KAISA_ADMIN_REQUIRED';
  end if;
  if p_decision is null or p_decision not in ('approved', 'rejected') then
    raise exception 'KAISA_INVALID_MEMBERSHIP_DECISION';
  end if;
  select * into v_membership from public.kaisa_organization_memberships
  where id = p_membership_id and organization_id = p_organization_id for update;
  if not found then raise exception 'KAISA_MEMBERSHIP_NOT_FOUND'; end if;
  if v_membership.status <> 'pending' or
    (p_intake_id is not null and v_membership.intake_id <> p_intake_id) then
    raise exception 'KAISA_MEMBERSHIP_NOT_PENDING';
  end if;
  if p_decision = 'approved' and (
    (v_membership.intake_file_required and public.kaisa_membership_document_names(v_membership.intake_id) = '[]'::jsonb)
    or (v_membership.intake_form_url is not null and not v_membership.intake_form_confirmed)
  ) then
    raise exception 'KAISA_MEMBERSHIP_REQUIREMENTS_INCOMPLETE';
  end if;
  update public.kaisa_organization_memberships
  set status = p_decision, role = 'Member', reviewed_at = now(), reviewed_by = auth.uid()
  where id = p_membership_id and organization_id = p_organization_id;
end;
$$;

create or replace function public.kaisa_org_admin_review_membership(
  p_membership_id uuid, p_organization_id uuid, p_decision text
)
returns void language sql security definer set search_path = '' as $$
  select public.kaisa_org_admin_review_membership(p_membership_id, p_organization_id, p_decision, null);
$$;

revoke all on function public.kaisa_join_organization(uuid, text, text),
  public.kaisa_org_admin_review_membership(uuid, uuid, text, uuid),
  public.kaisa_org_admin_set_membership_requirements(uuid, uuid, uuid, text, boolean, text, text),
  public.kaisa_resident_membership_intake(uuid), public.kaisa_confirm_membership_form(uuid, text),
  public.kaisa_org_admin_membership_intake(uuid) from public, anon;
grant execute on function public.kaisa_join_organization(uuid, text, text),
  public.kaisa_org_admin_review_membership(uuid, uuid, text, uuid),
  public.kaisa_org_admin_set_membership_requirements(uuid, uuid, uuid, text, boolean, text, text),
  public.kaisa_resident_membership_intake(uuid), public.kaisa_confirm_membership_form(uuid, text),
  public.kaisa_org_admin_membership_intake(uuid) to authenticated;
commit;
