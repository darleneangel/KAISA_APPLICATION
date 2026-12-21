begin;

create table kaisa_monitoring_private.verification_review_archives (
  request_id uuid primary key references public.kaisa_identity_requests(id),
  actor_id uuid not null,
  archived_at timestamptz not null default now(),
  reason text not null check (reason in ('retention', 'administrative')),
  notes text check (length(notes) <= 400)
);
alter table kaisa_monitoring_private.verification_review_archives enable row level security;
revoke all on kaisa_monitoring_private.verification_review_archives from public, anon, authenticated;

create function public.kaisa_community_verification_archives()
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
begin
  perform kaisa_monitoring_private.require_community_assignments();
  return (
    select coalesce(jsonb_object_agg(a.request_id, jsonb_build_object(
      'archived_at', a.archived_at, 'reason', a.reason, 'notes', a.notes,
      'actor', coalesce(nullif(btrim(p.full_name), ''), u.email)
    )), '{}'::jsonb)
    from kaisa_monitoring_private.verification_review_archives a
    left join public.resident_profiles p on p.user_id = a.actor_id
    left join auth.users u on u.id = a.actor_id
  );
end;
$$;

create function public.kaisa_community_archive_verification(
  p_request_id uuid, p_reason text, p_notes text default null
)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  notes text := nullif(btrim(p_notes), '');
begin
  perform kaisa_monitoring_private.require_community_assignments();
  if p_reason is null or p_reason not in ('retention', 'administrative') or length(notes) > 400 then
    raise exception 'Choose a valid archive reason and use at most 400 characters for notes.' using errcode = '22023';
  end if;
  perform 1 from public.kaisa_identity_requests where id = p_request_id
    and status in ('approved', 'rejected') and reviewed_at is not null for share;
  if not found then
    raise exception 'Only completed reviews may be archived.' using errcode = '22023';
  end if;
  insert into kaisa_monitoring_private.verification_review_archives (request_id, actor_id, reason, notes)
    values (p_request_id, auth.uid(), p_reason, notes)
    on conflict (request_id) do nothing;
  if not found then
    raise exception 'This review is already archived.' using errcode = '40001';
  end if;
end;
$$;

revoke all on function public.kaisa_community_verification_archives(),
  public.kaisa_community_archive_verification(uuid,text,text) from public, anon, authenticated;
grant execute on function public.kaisa_community_verification_archives(),
  public.kaisa_community_archive_verification(uuid,text,text) to authenticated;

notify pgrst, 'reload schema';
commit;
