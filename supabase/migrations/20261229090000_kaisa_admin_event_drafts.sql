begin;

-- Partial forms cannot satisfy the published event and venue constraints.
-- Keep them outside the resident-facing tables until the publish transaction.
create table kaisa_monitoring_private.event_drafts (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.kaisa_organizations(id),
  event_id uuid unique references public.kaisa_events(id) on delete cascade,
  payload jsonb not null,
  cancellation jsonb
);
alter table kaisa_monitoring_private.event_drafts enable row level security;
revoke all on kaisa_monitoring_private.event_drafts from public, anon, authenticated;

create or replace function public.kaisa_admin_event_schedule_v2(p_organization_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_schedule jsonb := public.kaisa_admin_event_schedule(p_organization_id);
  v_admin boolean := public.kaisa_admin_is_allowed(p_organization_id);
begin
  return coalesce((
    select jsonb_agg(item.value || jsonb_build_object(
      'contact_phone', e.contact_phone, 'bayanihan_hours', e.bayanihan_hours
    ) || case when e.status = 'draft' then coalesce(d.payload, '{}'::jsonb)
              else coalesce(d.payload, '{}'::jsonb) - 'open_immediately' end
    order by item.ordinality)
    from jsonb_array_elements(v_schedule) with ordinality as item(value, ordinality)
    join public.kaisa_events e on e.id = (item.value->>'event_id')::uuid
    left join kaisa_monitoring_private.event_drafts d
      on d.event_id = e.id and d.organization_id = p_organization_id and v_admin
    where exists (select from public.kaisa_event_checkin_sessions s
      where s.event_id = e.id and s.organization_id = p_organization_id)
  ), '[]'::jsonb) || coalesce((
    select jsonb_agg(d.payload || jsonb_build_object(
      'event_id', d.id, 'standalone_draft', true,
      'status', case when d.cancellation is null then 'draft' else 'cancelled' end,
      'cancellation', d.cancellation,
      'registered', 0, 'present', 0, 'completed', 0
    ))
    from kaisa_monitoring_private.event_drafts d
    where v_admin and d.organization_id = p_organization_id and d.event_id is null
  ), '[]'::jsonb);
end;
$$;

create function public.kaisa_admin_write_event_draft(
  p_organization_id uuid, p_event_id uuid, p_event jsonb, p_publish boolean
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_draft kaisa_monitoring_private.event_drafts%rowtype;
  v_event_id uuid;
  v_payload jsonb;
  v_now timestamptz := statement_timestamp();
begin
  if not coalesce(public.kaisa_admin_is_allowed(p_organization_id), false) then
    raise exception 'KAISA_ORG_ADMIN_NOT_AUTHORIZED' using errcode = '42501';
  end if;
  if jsonb_typeof(p_event) is distinct from 'object' or p_publish is null
     or octet_length(p_event::text) > 65536 then
    raise exception 'KAISA_INVALID_EVENT_DATA';
  end if;
  -- Only allow editor fields to overlay the authorized schedule.
  select jsonb_object_agg(key, value) into v_payload from jsonb_each(p_event)
  where key in ('title','category','description','objectives','assembly_venue',
    'location','starts_at','ends_at','capacity','contact_name','contact_phone',
    'contact_email','bayanihan_hours','instructions','audience','registration_mode',
    'registration_opens_at','registration_closes_at','registration_form',
    'attendance_tracking','cover_image_path','open_immediately','certificate_note','plan_certificates');
  if v_payload is null or (v_payload->>'cover_image_path' is not null and
    v_payload->>'cover_image_path' !~ ('^' || p_organization_id::text ||
      '/[A-Za-z0-9_-]+\.(jpg|jpeg|png|webp)$')) then
    raise exception 'KAISA_INVALID_EVENT_DATA';
  end if;
  if p_event_id is not null then
    select * into v_draft from kaisa_monitoring_private.event_drafts
    where organization_id = p_organization_id and id = p_event_id for update;
    if found then
      if v_draft.cancellation is not null then raise exception 'KAISA_EVENT_NOT_EDITABLE'; end if;
      v_event_id := v_draft.event_id;
    else
      v_event_id := p_event_id;
    end if;
    if v_event_id is not null then
      perform 1 from public.kaisa_events e
      join public.kaisa_event_checkin_sessions s on s.event_id = e.id
      where e.id = v_event_id and s.organization_id = p_organization_id
        and e.status = 'draft' for update of e;
      if not found then raise exception 'KAISA_EVENT_NOT_EDITABLE'; end if;
    end if;
  end if;
  if not p_publish then
    insert into kaisa_monitoring_private.event_drafts(id, organization_id, event_id, payload)
    values (coalesce(p_event_id, gen_random_uuid()), p_organization_id, v_event_id, v_payload)
    on conflict (id) do update set payload = excluded.payload
    where event_drafts.organization_id = excluded.organization_id
      and event_drafts.event_id is not distinct from excluded.event_id
    returning id into v_event_id;
    if not found then raise exception 'KAISA_EVENT_NOT_EDITABLE'; end if;
    return v_event_id;
  end if;

  if nullif(btrim(v_payload->>'description'), '') is null
     or nullif(btrim(v_payload->>'objectives'), '') is null
     or nullif(v_payload->>'category', '') is null
     or nullif(v_payload->>'audience', '') is null
     or nullif(v_payload->>'registration_mode', '') is null then
    raise exception 'KAISA_INVALID_EVENT_DATA';
  end if;
  if v_payload->>'registration_mode' = 'instant' then
    if v_payload->>'open_immediately' = 'true' then
      v_payload := v_payload || jsonb_build_object('registration_opens_at', v_now);
    elsif (v_payload->>'registration_opens_at')::timestamptz is null
       or (v_payload->>'registration_opens_at')::timestamptz < v_now then
      raise exception 'KAISA_REGISTRATION_OPENING_PASSED';
    end if;
    if (v_payload->>'registration_closes_at')::timestamptz is null then
      raise exception 'KAISA_INVALID_REGISTRATION_WINDOW';
    end if;
  end if;
  v_event_id := public.kaisa_admin_save_event_v2(p_organization_id, v_event_id, v_payload);
  perform public.kaisa_admin_publish_event(p_organization_id, v_event_id);
  -- Keep only administrative certificate notes after publication.
  insert into kaisa_monitoring_private.event_drafts(id, organization_id, event_id, payload)
  values (coalesce(p_event_id, v_event_id), p_organization_id, v_event_id,
    jsonb_build_object('certificate_note', v_payload->>'certificate_note',
      'plan_certificates', v_payload->'plan_certificates'))
  on conflict (id) do update set event_id = excluded.event_id, payload = excluded.payload;
  return v_event_id;
end;
$$;
revoke all on function public.kaisa_admin_write_event_draft(uuid,uuid,jsonb,boolean)
  from public, anon, authenticated;
grant execute on function public.kaisa_admin_write_event_draft(uuid,uuid,jsonb,boolean)
  to authenticated;
-- A standalone draft has no check-in session for the regular cancellation RPC.
create function public.kaisa_admin_cancel_event_draft(
  p_organization_id uuid, p_event_id uuid, p_reason text
) returns void language plpgsql security definer set search_path = '' as $$
begin
  if not coalesce(public.kaisa_admin_is_allowed(p_organization_id), false) then
    raise exception 'KAISA_ORG_ADMIN_NOT_AUTHORIZED' using errcode = '42501';
  end if;
  if nullif(btrim(p_reason), '') is null or char_length(p_reason) > 1000 then
    raise exception 'KAISA_INVALID_CANCELLATION_REASON';
  end if;
  update kaisa_monitoring_private.event_drafts
  set cancellation = jsonb_build_object('source','organization_admin',
    'reason', btrim(p_reason), 'decided_at', statement_timestamp(), 'actor_id', auth.uid())
  where id = p_event_id and organization_id = p_organization_id
    and cancellation is null and event_id is null;
  if not found then raise exception 'KAISA_EVENT_NOT_EDITABLE'; end if;
end;
$$;
revoke all on function public.kaisa_admin_cancel_event_draft(uuid,uuid,text)
  from public, anon, authenticated;
grant execute on function public.kaisa_admin_cancel_event_draft(uuid,uuid,text)
  to authenticated;

notify pgrst, 'reload schema';
commit;
