begin;

create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net with schema extensions;

do $$
begin
  if not exists (select 1 from vault.secrets where name = 'kaisa_mail_dispatch_token') then
    perform vault.create_secret(
      replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
      'kaisa_mail_dispatch_token'
    );
  end if;
end;
$$;

create function kaisa_delivery_private.request_mail_dispatch()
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
revoke execute on function kaisa_delivery_private.request_mail_dispatch()
from public, anon, authenticated;

select cron.schedule('kaisa-resident-mail', '*/2 * * * *',
  'select kaisa_delivery_private.request_mail_dispatch()');
select cron.schedule('kaisa-event-reminders', '*/15 * * * *',
  'select public.kaisa_deliver_event_reminders()');

commit;
