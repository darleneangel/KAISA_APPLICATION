begin;

create table kaisa_delivery_private.certificate_mail (
  certificate_id uuid primary key references public.kaisa_resident_certificates(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'sent', 'skipped', 'failed')),
  attempts integer not null default 0,
  created_at timestamptz not null default now(),
  next_attempt_at timestamptz not null default now(),
  lease_until timestamptz,
  finished_at timestamptz,
  last_error text
);
alter table kaisa_delivery_private.certificate_mail enable row level security;
revoke all on kaisa_delivery_private.certificate_mail from public, anon, authenticated;
create index certificate_mail_due on kaisa_delivery_private.certificate_mail(next_attempt_at, certificate_id)
where status = 'pending';

-- Extend the existing issuance trigger so the inbox and outbox commit together.
create or replace function public.kaisa_notify_certificate()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.kaisa_notifications(recipient_id, kind, title, body, target_path, dedupe_key)
  values (new.resident_id, 'certificate', 'New eCertificate issued',
    left(new.title, 500), '/resident/profile?tab=certificates', 'certificate:' || new.id::text)
  on conflict (dedupe_key) do nothing;

  if nullif(btrim(new.storage_path), '') is not null then
    insert into kaisa_delivery_private.certificate_mail(certificate_id) values (new.id)
    on conflict do nothing;
  end if;
  return new;
end;
$$;
revoke execute on function public.kaisa_notify_certificate() from public, anon, authenticated;

create function public.kaisa_claim_certificate_mail()
returns table (job_id uuid, attempt integer)
language plpgsql security definer set search_path = '' as $$
begin
  update kaisa_delivery_private.certificate_mail j
    set status = 'failed', finished_at = now(), last_error = 'Delivery attempts exhausted'
    where j.status = 'pending' and j.attempts >= 5
      and coalesce(j.lease_until, '-infinity') <= now();
  return query
    with due as (
      select c.certificate_id from kaisa_delivery_private.certificate_mail c
      where c.status = 'pending' and c.next_attempt_at <= now()
        and coalesce(c.lease_until, '-infinity') <= now()
      order by c.next_attempt_at, c.certificate_id limit 3 for update skip locked
    )
    update kaisa_delivery_private.certificate_mail c
    set lease_until = now() + interval '4 minutes', attempts = c.attempts + 1
    from due where c.certificate_id = due.certificate_id
    returning c.certificate_id, c.attempts;
end;
$$;

create function public.kaisa_certificate_mail_recipient(p_job_id uuid, p_attempt integer)
returns table (email text, content_title text)
language sql stable security definer set search_path = '' as $$
  select u.email::text, c.title
  from kaisa_delivery_private.certificate_mail j
  join public.kaisa_resident_certificates c on c.id = j.certificate_id
  join auth.users u on u.id = c.resident_id
  where j.certificate_id = p_job_id and j.attempts = p_attempt
    and j.lease_until > now() and j.status = 'pending'
    and u.email_confirmed_at is not null and u.deleted_at is null
    and coalesce(u.banned_until, '-infinity') <= now() and nullif(btrim(u.email), '') is not null
    and exists (
      select 1 from storage.objects o where o.bucket_id = 'kaisa-certificates' and o.name = c.storage_path
    );
$$;

create function public.kaisa_finish_certificate_mail(
  p_job_id uuid, p_attempt integer, p_result text, p_error text default null
)
returns void language sql security definer set search_path = '' as $$
  update kaisa_delivery_private.certificate_mail j
  set status = case when p_result = 'retry' and j.attempts >= 5 then 'failed'
                    when p_result = 'retry' then 'pending' else p_result end,
    lease_until = null, last_error = left(p_error, 160),
    finished_at = case when p_result <> 'retry' or j.attempts >= 5 then now() end,
    next_attempt_at = now() + interval '5 minutes' * power(2, greatest(j.attempts - 1, 0))
  where j.certificate_id = p_job_id and j.attempts = p_attempt and j.lease_until > now()
    and j.status = 'pending' and p_result in ('sent', 'skipped', 'failed', 'retry');
$$;

create function public.kaisa_authorize_mail_dispatch(p_token text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from vault.decrypted_secrets s
    where s.name = 'kaisa_mail_dispatch_token'
      and length(p_token) = 64 and sha256(convert_to(p_token, 'UTF8')) = sha256(convert_to(s.decrypted_secret, 'UTF8'))
  );
$$;

revoke execute on function public.kaisa_claim_certificate_mail(),
  public.kaisa_certificate_mail_recipient(uuid, integer),
  public.kaisa_finish_certificate_mail(uuid, integer, text, text),
  public.kaisa_authorize_mail_dispatch(text) from public, anon, authenticated;
grant execute on function public.kaisa_claim_certificate_mail(),
  public.kaisa_certificate_mail_recipient(uuid, integer),
  public.kaisa_finish_certificate_mail(uuid, integer, text, text),
  public.kaisa_authorize_mail_dispatch(text) to service_role;

commit;

