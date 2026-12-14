begin;

create table kaisa_delivery_private.staff_invitation_mail (
  invitation_id uuid primary key references public.kaisa_org_staff_invitations(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'sent', 'skipped', 'failed')),
  attempts integer not null default 0,
  next_attempt_at timestamptz not null default now(),
  lease_until timestamptz,
  last_error text
);
alter table kaisa_delivery_private.staff_invitation_mail enable row level security;
revoke all on kaisa_delivery_private.staff_invitation_mail from public, anon, authenticated;
create index staff_invitation_mail_due
  on kaisa_delivery_private.staff_invitation_mail (next_attempt_at, invitation_id)
  where status = 'pending';

create function kaisa_delivery_private.notify_staff_invitation()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.kaisa_notifications (recipient_id, kind, title, body, target_path, dedupe_key)
  select new.invited_user_id, 'organization', 'New organization staff invitation',
    left(o.name || ' invited you to serve as ' || new.proposed_designation || '.', 500),
    '/resident/staff-invitations?invitation=' || new.id::text, 'staff-invitation:' || new.id::text
  from public.kaisa_organizations o where o.id = new.organization_id
  on conflict (dedupe_key) do nothing;
  insert into kaisa_delivery_private.staff_invitation_mail (invitation_id) values (new.id)
  on conflict do nothing;
  return new;
end;
$$;
revoke all on function kaisa_delivery_private.notify_staff_invitation() from public, anon, authenticated;

create trigger kaisa_notify_new_staff_invitation
after insert on public.kaisa_org_staff_invitations
for each row when (new.status = 'pending')
execute function kaisa_delivery_private.notify_staff_invitation();

create function public.kaisa_claim_staff_invitation_mail()
returns table (job_id uuid, attempt integer)
language plpgsql security definer set search_path = '' as $$
begin
  update kaisa_delivery_private.staff_invitation_mail j
  set status = 'failed', lease_until = null, last_error = 'Delivery attempts exhausted'
  where j.status = 'pending' and j.attempts >= 5
    and coalesce(j.lease_until, '-infinity') <= now();

  return query
  with due as (
    select j.invitation_id from kaisa_delivery_private.staff_invitation_mail j
    where j.status = 'pending' and j.next_attempt_at <= now()
      and coalesce(j.lease_until, '-infinity') <= now()
    order by j.next_attempt_at, j.invitation_id limit 2 for update skip locked
  )
  update kaisa_delivery_private.staff_invitation_mail j
  set lease_until = now() + interval '4 minutes', attempts = j.attempts + 1
  from due where j.invitation_id = due.invitation_id
  returning j.invitation_id, j.attempts;
end;
$$;

create function public.kaisa_staff_invitation_mail_recipient(p_job_id uuid, p_attempt integer)
returns table (email text, organization text, content_title text, invitation_id uuid)
language sql stable security definer set search_path = '' as $$
  select u.email::text, o.name, i.proposed_designation, i.id
  from kaisa_delivery_private.staff_invitation_mail j
  join public.kaisa_org_staff_invitations i on i.id = j.invitation_id
  join public.kaisa_organizations o on o.id = i.organization_id
  join auth.users u on u.id = i.invited_user_id
  where j.invitation_id = p_job_id and j.attempts = p_attempt and j.lease_until > now()
    and j.status = 'pending' and i.status = 'pending' and i.expires_at > now()
    and o.status = 'published' and u.email_confirmed_at is not null and u.deleted_at is null
    and coalesce(u.banned_until, '-infinity') <= now() and nullif(btrim(u.email), '') is not null
    and public.kaisa_is_tier2(u.id);
$$;

create function public.kaisa_finish_staff_invitation_mail(
  p_job_id uuid, p_attempt integer, p_result text, p_error text default null
)
returns void language sql security definer set search_path = '' as $$
  update kaisa_delivery_private.staff_invitation_mail j
  set status = case when p_result = 'retry' and j.attempts >= 5 then 'failed'
                    when p_result = 'retry' then 'pending' else p_result end,
      lease_until = null,
      last_error = left(p_error, 160),
      next_attempt_at = now() + interval '5 minutes' * power(2, greatest(j.attempts - 1, 0))
  where j.invitation_id = p_job_id and j.attempts = p_attempt and j.lease_until > now()
    and j.status = 'pending' and p_result in ('sent', 'skipped', 'failed', 'retry');
$$;

create function public.kaisa_org_staff_invitation_email_status(p_organization_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.kaisa_admin_is_allowed(p_organization_id) then
    raise exception 'KAISA_ADMIN_REQUIRED';
  end if;
  return coalesce((
    select jsonb_object_agg(i.id::text, j.status)
    from public.kaisa_org_staff_invitations i
    join kaisa_delivery_private.staff_invitation_mail j on j.invitation_id = i.id
    where i.organization_id = p_organization_id
  ), '{}'::jsonb);
end;
$$;

revoke all on function public.kaisa_claim_staff_invitation_mail(),
  public.kaisa_staff_invitation_mail_recipient(uuid, integer),
  public.kaisa_finish_staff_invitation_mail(uuid, integer, text, text),
  public.kaisa_org_staff_invitation_email_status(uuid) from public, anon, authenticated;
grant execute on function public.kaisa_claim_staff_invitation_mail(),
  public.kaisa_staff_invitation_mail_recipient(uuid, integer),
  public.kaisa_finish_staff_invitation_mail(uuid, integer, text, text) to service_role;
grant execute on function public.kaisa_org_staff_invitation_email_status(uuid) to authenticated;

-- Reuse the existing mail cron job and request authentication.
create or replace function kaisa_delivery_private.request_mail_dispatch()
returns void language plpgsql set search_path = '' as $$
declare
  worker_url text;
  worker_token text;
begin
  if not exists (
    select 1 from kaisa_delivery_private.certificate_mail j
    where j.status = 'pending' and j.next_attempt_at <= now()
      and coalesce(j.lease_until, '-infinity') <= now()
  ) and not exists (
    select 1 from public.kaisa_org_announcement_email_jobs j
    where j.status = 'pending' and j.queued_for_followers and j.next_attempt_at <= now()
      and coalesce(j.lease_until, '-infinity') <= now()
  ) and not exists (
    select 1 from kaisa_delivery_private.staff_invitation_mail j
    where j.status = 'pending' and j.next_attempt_at <= now()
      and coalesce(j.lease_until, '-infinity') <= now()
  ) then
    return;
  end if;
  select decrypted_secret into worker_url from vault.decrypted_secrets
    where name = 'kaisa_mail_worker_url';
  select decrypted_secret into worker_token from vault.decrypted_secrets
    where name = 'kaisa_mail_dispatch_token';
  if worker_url is null or worker_token is null then return; end if;
  perform net.http_post(
    url := worker_url,
    headers := jsonb_build_object('Authorization','Bearer ' || worker_token,
      'Content-Type','application/json'),
    body := '{}'::jsonb,
    timeout_milliseconds := 115000
  );
end;
$$;
revoke all on function kaisa_delivery_private.request_mail_dispatch()
from public, anon, authenticated;

commit;
