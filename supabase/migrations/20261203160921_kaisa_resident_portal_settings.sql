begin;

create table public.kaisa_user_preferences (
  user_id uuid primary key references auth.users(id) on delete cascade,
  organization_email boolean not null default false,
  event_reminders boolean not null default false,
  account_updates boolean not null default false,
  theme_mode text not null default 'system' check (theme_mode in ('light', 'dark', 'system')),
  updated_at timestamptz not null default now()
);
alter table public.kaisa_user_preferences enable row level security;
revoke all on public.kaisa_user_preferences from public, anon, authenticated;
grant select, insert, update on public.kaisa_user_preferences to authenticated;
create policy kaisa_preferences_owner on public.kaisa_user_preferences
  for all to authenticated using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create schema if not exists kaisa_delivery_private;
revoke all on schema kaisa_delivery_private from public;
create function kaisa_delivery_private.touch_preferences()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end;
$$;
create trigger kaisa_touch_preferences before insert or update
on public.kaisa_user_preferences for each row
execute function kaisa_delivery_private.touch_preferences();

alter table public.kaisa_event_feedback
  drop constraint kaisa_event_feedback_feedback_check,
  add constraint kaisa_event_feedback_feedback_check check (char_length(btrim(feedback)) <= 2000);
alter table public.kaisa_organization_feedback
  drop constraint kaisa_organization_feedback_comment_check,
  add constraint kaisa_organization_feedback_comment_check check (char_length(btrim(comment)) <= 1200);

grant select on public.kaisa_event_feedback, public.kaisa_organization_feedback to authenticated;
grant insert (event_id, user_id, rating, feedback) on public.kaisa_event_feedback to authenticated;
grant insert (organization_id, user_id, rating, comment) on public.kaisa_organization_feedback to authenticated;
create policy kaisa_event_feedback_read_own on public.kaisa_event_feedback
  for select to authenticated using (user_id = (select auth.uid()));
create policy kaisa_org_feedback_read_own on public.kaisa_organization_feedback
  for select to authenticated using (user_id = (select auth.uid()));

create policy kaisa_event_feedback_insert_eligible on public.kaisa_event_feedback
  for insert to authenticated with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from public.kaisa_events e
      join public.kaisa_event_attendance a on a.event_id = e.id
      where e.id = kaisa_event_feedback.event_id and e.status = 'published'
        and a.user_id = (select auth.uid()) and a.checked_in_by is not null
        and a.checked_out_at is not null and a.checked_out_by is not null
    )
  );

create policy kaisa_org_feedback_insert_eligible on public.kaisa_organization_feedback
  for insert to authenticated with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from public.kaisa_organization_memberships m
      join public.kaisa_organizations o on o.id = m.organization_id and o.status = 'published'
      where m.organization_id = kaisa_organization_feedback.organization_id
        and m.user_id = (select auth.uid()) and m.status = 'approved'
        and lower(m.role) = 'member'
    )
  );

insert into storage.buckets (id, name, public, allowed_mime_types)
values ('kaisa-certificates', 'kaisa-certificates', false, array['application/pdf'])
on conflict (id) do nothing;

create policy kaisa_certificate_owner_pdf on storage.objects
  for select to authenticated using (
    bucket_id = 'kaisa-certificates' and exists (
      select 1 from public.kaisa_resident_certificates c
      where c.resident_id = (select auth.uid()) and c.storage_path = objects.name
    )
  );

alter table public.kaisa_org_announcement_email_jobs
  alter column announcement_id drop not null,
  add column event_id uuid references public.kaisa_events(id) on delete cascade,
  add column queued_for_followers boolean not null default false,
  add column lease_until timestamptz,
  add column next_attempt_at timestamptz not null default now(),
  add column first_attempt_at timestamptz,
  add constraint kaisa_email_exactly_one_source check (num_nonnulls(announcement_id, event_id) = 1),
  add unique (event_id, recipient_id);
create index kaisa_followed_email_pending_idx
  on public.kaisa_org_announcement_email_jobs (next_attempt_at, id)
  where queued_for_followers and status = 'pending';

create function kaisa_delivery_private.enqueue_followers(
  organization uuid, announcement uuid, event uuid
)
returns void language sql security definer set search_path = '' as $$
  insert into public.kaisa_org_announcement_email_jobs
    (announcement_id, event_id, recipient_id, queued_for_followers)
  select announcement, event, f.user_id, true
  from public.kaisa_organization_follows f
  join public.kaisa_user_preferences p on p.user_id = f.user_id and p.organization_email
  join public.kaisa_organizations o on o.id = f.organization_id and o.status = 'published'
  where f.organization_id = organization
  on conflict do nothing;
$$;

create function kaisa_delivery_private.queue_announcement()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.visibility = 'public' and new.notify_email then
    perform kaisa_delivery_private.enqueue_followers(new.organization_id, new.id, null);
  end if;
  return new;
end;
$$;
create trigger kaisa_queue_public_announcement after insert on public.kaisa_org_announcements
for each row execute function kaisa_delivery_private.queue_announcement();

create function kaisa_delivery_private.queue_event()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  event uuid;
  organization uuid;
begin
  if tg_table_name = 'kaisa_events' then
    event := new.id;
  else
    event := new.event_id;
  end if;
  select s.organization_id into organization
    from public.kaisa_event_checkin_sessions s
    join public.kaisa_events e on e.id = s.event_id
    where e.id = event and e.status = 'published' and e.starts_at > now();
  if organization is not null then
    perform kaisa_delivery_private.enqueue_followers(organization, null, event);
  end if;
  return new;
end;
$$;
create trigger kaisa_queue_published_event after insert or update of status on public.kaisa_events
for each row when (new.status = 'published')
execute function kaisa_delivery_private.queue_event();
create trigger kaisa_queue_linked_event after insert or update of event_id, organization_id
on public.kaisa_event_checkin_sessions
for each row execute function kaisa_delivery_private.queue_event();

create function public.kaisa_claim_followed_email_jobs(p_limit integer default 5)
returns table (job_id uuid, attempt integer) language plpgsql security definer set search_path = '' as $$
begin
  update public.kaisa_org_announcement_email_jobs j
    set status = 'failed', last_error = 'Retry window exhausted'
    where j.status = 'pending' and j.queued_for_followers
      and coalesce(j.lease_until, '-infinity') <= now()
      and (j.attempts >= 5 or j.first_attempt_at < now() - interval '20 hours');

  return query
  with eligible as (
    select j.id from public.kaisa_org_announcement_email_jobs j
    where j.status = 'pending' and j.queued_for_followers and j.next_attempt_at <= now()
      and coalesce(j.lease_until, '-infinity') <= now()
    order by j.next_attempt_at, j.id
    limit greatest(1, least(coalesce(p_limit, 5), 5))
    for update skip locked
  )
  update public.kaisa_org_announcement_email_jobs j
    set lease_until = now() + interval '3 minutes', attempts = j.attempts + 1,
        first_attempt_at = coalesce(j.first_attempt_at, now())
    from eligible
    where j.id = eligible.id
    returning j.id, j.attempts;
end;
$$;

create function public.kaisa_followed_email_recipient(p_job_id uuid, p_attempt integer)
returns table (email text, content_title text, organization text, event_id uuid, organization_id uuid)
language sql stable security definer set search_path = '' as $$
  select u.email::text, coalesce(a.title, e.title), o.name, e.id, o.id
  from public.kaisa_org_announcement_email_jobs j
  join auth.users u on u.id = j.recipient_id and u.email_confirmed_at is not null
    and u.deleted_at is null and coalesce(u.banned_until, '-infinity') <= now()
  join public.kaisa_user_preferences p on p.user_id = j.recipient_id and p.organization_email
  left join public.kaisa_org_announcements a on a.id = j.announcement_id and a.visibility = 'public' and a.notify_email
  left join public.kaisa_events e on e.id = j.event_id and e.status = 'published' and e.starts_at > now()
  left join public.kaisa_event_checkin_sessions s on s.event_id = e.id
  join public.kaisa_organizations o on o.id = coalesce(a.organization_id, s.organization_id)
    and o.status = 'published'
  join public.kaisa_organization_follows f on f.user_id = j.recipient_id and f.organization_id = o.id
  where j.id = p_job_id and j.status = 'pending' and j.queued_for_followers
    and j.lease_until > now() and j.attempts = p_attempt and nullif(btrim(u.email), '') is not null;
$$;

create function public.kaisa_finish_followed_email_job(
  p_job_id uuid, p_attempt integer, p_result text, p_error text default null
)
returns void language sql security definer set search_path = '' as $$
  update public.kaisa_org_announcement_email_jobs j
  set status = case when p_result = 'retry' and j.attempts >= 5 then 'failed'
                    when p_result = 'retry' then 'pending' else p_result end,
      last_error = left(p_error, 160),
      sent_at = case when p_result = 'sent' then now() end,
      next_attempt_at = now() + interval '5 minutes' * power(2, greatest(j.attempts - 1, 0)),
      lease_until = null
  where j.id = p_job_id and j.status = 'pending' and j.queued_for_followers
    and j.lease_until > now() and j.attempts = p_attempt
    and p_result in ('sent', 'skipped', 'failed', 'retry');
$$;
revoke execute on function public.kaisa_claim_followed_email_jobs(integer),
  public.kaisa_followed_email_recipient(uuid, integer),
  public.kaisa_finish_followed_email_job(uuid, integer, text, text)
  from public, anon, authenticated;
grant execute on function public.kaisa_claim_followed_email_jobs(integer),
  public.kaisa_followed_email_recipient(uuid, integer),
  public.kaisa_finish_followed_email_job(uuid, integer, text, text)
  to service_role;


-- The Studio can publish its existing personalized PDF for a verified recipient.
-- A canonical path permits recovery when an upload succeeds before issuance.
create function kaisa_delivery_private.certificate_eligible(organization uuid, event uuid, recipient uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.kaisa_admin_is_allowed(organization) and exists (
    select 1 from public.kaisa_event_checkin_sessions s
    join public.kaisa_events e on e.id = s.event_id and e.status = 'published'
    join public.kaisa_event_attendance a on a.event_id = e.id
    join public.kaisa_event_registrations r on r.event_id = e.id and r.user_id = a.user_id
    join public.resident_profiles p on p.user_id = a.user_id
    where s.organization_id = organization and e.id = event and a.user_id = recipient
      and a.checked_in_at is not null and r.status in ('registered', 'attended')
      and public.kaisa_is_tier2(recipient)
      and length(btrim(concat_ws(' ', p.first_name, p.last_name))) > 0
  );
$$;

create function kaisa_delivery_private.certificate_upload_allowed(object_name text)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  parts text[] := regexp_match(object_name,
    '^([0-9a-f-]{36})/([0-9a-f-]{36})/([0-9a-f-]{36})[.]pdf$');
begin
  if parts is null or auth.uid() is null then return false; end if;
  return kaisa_delivery_private.certificate_eligible(parts[1]::uuid, parts[2]::uuid, parts[3]::uuid);
exception when invalid_text_representation then return false;
end;
$$;
revoke execute on function kaisa_delivery_private.certificate_eligible(uuid, uuid, uuid),
  kaisa_delivery_private.certificate_upload_allowed(text) from public;
grant execute on function kaisa_delivery_private.certificate_upload_allowed(text) to authenticated;
create policy kaisa_studio_upload_certificate on storage.objects for insert to authenticated
  with check (bucket_id = 'kaisa-certificates'
    and kaisa_delivery_private.certificate_upload_allowed(name));

create function public.kaisa_studio_issue_certificate(
  p_organization_id uuid, p_event_id uuid, p_resident_id uuid
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  object_path text := p_organization_id || '/' || p_event_id || '/' || p_resident_id || '.pdf';
  certificate_id uuid;
begin
  if auth.uid() is null or not coalesce(kaisa_delivery_private.certificate_eligible(
    p_organization_id, p_event_id, p_resident_id
  ), false) then
    raise exception 'KAISA_CERTIFICATE_ISSUANCE_NOT_ALLOWED';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(object_path, 0));
  select c.id into certificate_id from public.kaisa_resident_certificates c
    where c.resident_id = p_resident_id and c.event_id = p_event_id and c.storage_path = object_path;
  if found then return certificate_id; end if;
  if not exists (
    select 1 from storage.objects o where o.bucket_id = 'kaisa-certificates' and o.name = object_path
  ) then
    raise exception 'KAISA_CERTIFICATE_PDF_MISSING';
  end if;

  insert into public.kaisa_resident_certificates (resident_id, event_id, title, storage_path)
  select p_resident_id, e.id, 'Certificate of participation - ' || e.title, object_path
  from public.kaisa_events e where e.id = p_event_id
  returning id into certificate_id;
  return certificate_id;
end;
$$;
revoke execute on function public.kaisa_studio_issue_certificate(uuid, uuid, uuid) from public, anon;
grant execute on function public.kaisa_studio_issue_certificate(uuid, uuid, uuid) to authenticated;


-- Scheduled separately from external email delivery. Uses the existing inbox.
create function public.kaisa_deliver_event_reminders()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  inserted integer;
begin
  insert into public.kaisa_notifications(recipient_id, kind, title, body, target_path, dedupe_key)
  select r.user_id, 'event', 'Event coming up', left(e.title, 500), '/resident/my-events',
    'event-reminder:' || e.id::text || ':' || r.user_id::text
  from public.kaisa_events e
  join public.kaisa_event_registrations r on r.event_id = e.id and r.status = 'registered'
  join public.kaisa_user_preferences p on p.user_id = r.user_id and p.event_reminders
  where e.status = 'published' and e.starts_at > now() and e.starts_at <= now() + interval '24 hours'
  on conflict (dedupe_key) do nothing;
  get diagnostics inserted = row_count;
  return inserted;
end;
$$;
revoke execute on function public.kaisa_deliver_event_reminders() from public, anon, authenticated;
grant execute on function public.kaisa_deliver_event_reminders() to service_role;

create function kaisa_delivery_private.notify_profile_setup_complete()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.kaisa_notifications(recipient_id, kind, title, body, target_path, dedupe_key)
  select p.user_id, 'system', 'Resident profile completed',
    'Your resident profile is ready. Visit your profile to see your current verification status.',
    '/resident/profile', 'resident-profile-completed:' || p.user_id::text
  from public.kaisa_user_preferences p
  where p.user_id = new.user_id and p.account_updates
  on conflict (dedupe_key) do nothing;
  return new;
end;
$$;
create trigger kaisa_optional_profile_completion
after update of profile_completed on public.resident_profiles
for each row when (new.profile_completed is true and old.profile_completed is distinct from true)
execute function kaisa_delivery_private.notify_profile_setup_complete();

create function kaisa_delivery_private.notify_public_profile_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.kaisa_notifications(recipient_id, kind, title, body, target_path)
  select p.user_id, 'system', 'Public profile updated',
    'Your public profile information changed. You can review it in your resident profile.',
    '/resident/profile'
  from public.kaisa_user_preferences p
  where p.user_id = new.user_id and p.account_updates;
  return new;
end;
$$;
create trigger kaisa_optional_public_profile_change
after update of bio, avatar_path on public.resident_profiles
for each row when (old.bio is distinct from new.bio or old.avatar_path is distinct from new.avatar_path)
execute function kaisa_delivery_private.notify_public_profile_change();
commit;

