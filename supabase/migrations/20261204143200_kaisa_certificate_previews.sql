begin;

update storage.buckets
set allowed_mime_types = array['application/pdf', 'image/png']
where id = 'kaisa-certificates' and not public;

create or replace function kaisa_delivery_private.certificate_upload_allowed(object_name text)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  path_parts text[] := regexp_match(object_name,
    '^([0-9a-f-]{36})/([0-9a-f-]{36})/([0-9a-f-]{36})[.](pdf|png)$');
begin
  if path_parts is null or auth.uid() is null then return false; end if;
  return kaisa_delivery_private.certificate_eligible(
    path_parts[1]::uuid, path_parts[2]::uuid, path_parts[3]::uuid
  );
exception when invalid_text_representation then return false;
end;
$$;

alter policy kaisa_certificate_owner_pdf on storage.objects using (
  bucket_id = 'kaisa-certificates' and exists (
    select 1 from public.kaisa_resident_certificates c
    where c.resident_id = (select auth.uid())
      and (c.storage_path = objects.name or
        (right(c.storage_path, 4) = '.pdf' and
          left(c.storage_path, -4) || '.png' = objects.name))
  )
);

-- The issuer can recover the original PDF after an interrupted upload. This
-- lets an issuance retry produce the image from the exact stored certificate.
create policy kaisa_studio_read_certificate_pdf on storage.objects
for select to authenticated using (
  bucket_id = 'kaisa-certificates' and right(name, 4) = '.pdf'
  and kaisa_delivery_private.certificate_upload_allowed(name)
);

create function public.kaisa_studio_issue_certificate_with_image(
  p_organization_id uuid, p_event_id uuid, p_resident_id uuid
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  image_path text := p_organization_id || '/' || p_event_id || '/' || p_resident_id || '.png';
begin
  if auth.uid() is null or not coalesce(kaisa_delivery_private.certificate_eligible(
    p_organization_id, p_event_id, p_resident_id
  ), false) then
    raise exception 'KAISA_CERTIFICATE_ISSUANCE_NOT_ALLOWED';
  end if;
  if not exists (
    select 1 from storage.objects
    where bucket_id = 'kaisa-certificates' and name = image_path
  ) then
    raise exception 'KAISA_CERTIFICATE_IMAGE_MISSING';
  end if;
  return public.kaisa_studio_issue_certificate(p_organization_id, p_event_id, p_resident_id);
end;
$$;
revoke execute on function public.kaisa_studio_issue_certificate_with_image(uuid, uuid, uuid)
from public, anon;
grant execute on function public.kaisa_studio_issue_certificate_with_image(uuid, uuid, uuid)
to authenticated;

commit;
