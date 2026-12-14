
-- Review and promote to a Supabase migration before enabling the hosted API.
begin;

-- A separate private bucket keeps existing ID policies away from screened evidence.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('kaisa-screened-identity','kaisa-screened-identity',false,5242880,array['image/jpeg']);

grant select on public.resident_profiles, public.kaisa_identity_requests to service_role;
grant insert on public.kaisa_identity_requests to service_role;

create table public.kaisa_identity_capture_challenges (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  direction text not null check (direction in ('left', 'right')),
  expires_at timestamptz not null
);
create index on public.kaisa_identity_capture_challenges (user_id);
create index on public.kaisa_identity_capture_challenges (expires_at);
alter table public.kaisa_identity_capture_challenges enable row level security;
revoke all on public.kaisa_identity_capture_challenges from public, anon, authenticated;
grant select, insert, delete on public.kaisa_identity_capture_challenges to service_role;

create table public.kaisa_identity_screenings (
  request_id uuid primary key references public.kaisa_identity_requests(id) on delete cascade,
  screening jsonb not null check (
    jsonb_typeof(screening) = 'object'
    and screening ?& array['outcome', 'ocr']
    and screening->>'outcome' in ('passed','review_required','retry_required','processing_error')
    and screening->>'ocr' in ('matched','review_required','unreadable','unavailable')
  ),
  privacy_version text not null,
  screened_at timestamptz not null default now()
);
alter table public.kaisa_identity_screenings enable row level security;
revoke all on public.kaisa_identity_screenings from public, anon, authenticated;
grant select, insert on public.kaisa_identity_screenings to service_role;

create function public.kaisa_community_affairs_can_review()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from auth.users as account
    where account.id = (select auth.uid())
      and account.raw_app_meta_data->'is_super_admin' = 'true'::jsonb
      and account.raw_app_meta_data->>'kaisa_lgu_role' = 'lgu_verification_admin'
  )
$$;
revoke all on function public.kaisa_community_affairs_can_review() from public, anon;
grant execute on function public.kaisa_community_affairs_can_review() to authenticated;

create function public.kaisa_start_identity_capture(p_user uuid)
returns table (id uuid, direction text, expires_at bigint)
language plpgsql set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended(p_user::text, 77));
  if exists (select 1 from public.kaisa_identity_requests r where r.user_id = p_user and r.status = 'pending') then
    raise exception 'KAISA_IDENTITY_PENDING';
  end if;
  delete from public.kaisa_identity_capture_challenges c
   where c.user_id = p_user or c.expires_at <= now();
  return query
    insert into public.kaisa_identity_capture_challenges as c(user_id, direction, expires_at)
    values (p_user, case when random() < 0.5 then 'left' else 'right' end, now() + interval '3 minutes')
    returning c.id, c.direction, extract(epoch from c.expires_at)::bigint;
end;
$$;
revoke all on function public.kaisa_start_identity_capture(uuid) from public, anon, authenticated;
grant execute on function public.kaisa_start_identity_capture(uuid) to service_role;

create function public.kaisa_claim_identity_capture(p_user uuid, p_challenge uuid)
returns text
language sql set search_path = ''
as $$
  delete from public.kaisa_identity_capture_challenges c
  where c.id = p_challenge and c.user_id = p_user and c.expires_at > now()
  returning c.direction;
$$;
revoke all on function public.kaisa_claim_identity_capture(uuid, uuid) from public, anon, authenticated;
grant execute on function public.kaisa_claim_identity_capture(uuid, uuid) to service_role;

create function public.kaisa_submit_screened_identity(
  p_id uuid, p_user uuid, p_id_type text, p_screening jsonb, p_privacy text
)
returns void
language plpgsql set search_path = ''
as $$
declare document_path text := p_user::text || '/' || p_id::text || '.jpg';
begin
  if p_privacy <> 'kaisa-tier2-v1' or not exists (
    select 1 from storage.objects o where o.bucket_id = 'kaisa-screened-identity' and o.name = document_path
  ) then
    raise exception 'KAISA_IDENTITY_EVIDENCE_REQUIRED';
  end if;
  insert into public.kaisa_identity_requests(id, user_id, id_type, id_path)
    values (p_id, p_user, p_id_type, document_path);
  insert into public.kaisa_identity_screenings(request_id, screening, privacy_version)
    values (p_id, p_screening, p_privacy);
end;
$$;
revoke all on function public.kaisa_submit_screened_identity(uuid, uuid, text, jsonb, text) from public, anon, authenticated;
grant execute on function public.kaisa_submit_screened_identity(uuid, uuid, text, jsonb, text) to service_role;

-- Keep the older review path for legacy requests. Route screened requests to Community Affairs.
create or replace function public.kaisa_admin_review_identity(p_request_id uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare v_target uuid;
begin
  if auth.uid() is null or not public.kaisa_is_super_admin() then
    raise exception 'Super Admin access required';
  end if;
  select r.user_id into v_target from public.kaisa_identity_requests r
    where r.id = p_request_id and r.status = 'pending' for update;
  if v_target is null then raise exception 'Pending request not found'; end if;
  if exists(select 1 from public.kaisa_identity_screenings s where s.request_id = p_request_id) then
    raise exception 'Community Affairs review is required';
  end if;
  update public.kaisa_identity_requests set
    status = case when p_approve then 'approved' else 'rejected' end,
    reviewed_by = auth.uid(), reviewed_at = now(), review_note = left(p_note, 500)
    where id = p_request_id;
  if p_approve then
    insert into public.kaisa_entitlements(user_id,tier,approved_at,approved_by)
      values (v_target,2,now(),auth.uid())
      on conflict(user_id) do update set tier=2,approved_at=now(),approved_by=auth.uid();
  end if;
end;
$$;

create function public.kaisa_community_affairs_review_identity(
  p_request_id uuid, p_approve boolean, p_evidence_checked boolean
)
returns void language plpgsql security definer set search_path = '' as $$
declare v_target uuid;
begin
  if not public.kaisa_community_affairs_can_review() or p_evidence_checked is distinct from true
     or p_approve is null then
    raise exception 'Community Affairs authorization and evidence review required';
  end if;
  select r.user_id into v_target
    from public.kaisa_identity_requests r
    join public.kaisa_identity_screenings s on s.request_id = r.id
    where r.id = p_request_id and r.status = 'pending' for update of r;
  if v_target is null or v_target = auth.uid() then
    raise exception 'Pending request not available for review';
  end if;
  update public.kaisa_identity_requests set
    status = case when p_approve then 'approved' else 'rejected' end,
    reviewed_by = auth.uid(), reviewed_at = now(),
    review_note = 'Community Affairs reviewer confirmed independent evidence review.'
    where id = p_request_id;
  if p_approve then
    insert into public.kaisa_entitlements(user_id,tier,approved_at,approved_by)
      values (v_target,2,now(),auth.uid())
      on conflict(user_id) do update set tier=2,approved_at=now(),approved_by=auth.uid();
  end if;
end;
$$;
revoke all on function public.kaisa_community_affairs_review_identity(uuid, boolean, boolean) from public, anon;
grant execute on function public.kaisa_community_affairs_review_identity(uuid, boolean, boolean) to authenticated;

commit;
