alter table public.kaisa_events
  add column if not exists contact_phone text,
  add column if not exists bayanihan_hours numeric(4, 1) not null default 0;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'kaisa_events_contact_phone_valid'
      and conrelid = 'public.kaisa_events'::regclass
  ) then
    alter table public.kaisa_events
      add constraint kaisa_events_contact_phone_valid
      check (contact_phone is null or contact_phone ~ '^09[0-9]{9}$');
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'kaisa_events_bayanihan_hours_valid'
      and conrelid = 'public.kaisa_events'::regclass
  ) then
    alter table public.kaisa_events
      add constraint kaisa_events_bayanihan_hours_valid
      check (bayanihan_hours between 0 and 24);
  end if;
end;
$$;

create or replace function public.kaisa_admin_save_event_v2(
  p_organization_id uuid,
  p_event_id uuid,
  p_event jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_contact_phone text;
  v_bayanihan_hours numeric;
begin
  if jsonb_typeof(p_event) is distinct from 'object' then
    raise exception 'KAISA_INVALID_EVENT_DATA';
  end if;

  v_contact_phone := nullif(btrim(coalesce(p_event->>'contact_phone', '')), '');
  if v_contact_phone is not null
     and v_contact_phone !~ '^09[0-9]{9}$' then
    raise exception 'KAISA_INVALID_CONTACT_PHONE';
  end if;

  v_bayanihan_hours := nullif(p_event->>'bayanihan_hours', '')::numeric;
  if v_bayanihan_hours is null
     or v_bayanihan_hours < 0
     or v_bayanihan_hours > 24
     or v_bayanihan_hours * 2 <> trunc(v_bayanihan_hours * 2) then
    raise exception 'KAISA_INVALID_BAYANIHAN_HOURS';
  end if;

  v_id := public.kaisa_admin_save_event(
    p_organization_id,
    p_event_id,
    p_event
  );

  update public.kaisa_events e
  set contact_phone = v_contact_phone,
      bayanihan_hours = v_bayanihan_hours
  from public.kaisa_event_checkin_sessions s
  where e.id = v_id
    and s.event_id = e.id
    and s.organization_id = p_organization_id
    and e.status = 'draft';

  if not found then
    raise exception 'KAISA_EVENT_NOT_ASSIGNED_TO_ORGANIZATION';
  end if;

  return v_id;
end;
$$;
revoke all on function public.kaisa_admin_save_event_v2(uuid, uuid, jsonb)
  from public, anon;
grant execute on function public.kaisa_admin_save_event_v2(uuid, uuid, jsonb)
  to authenticated;

create or replace function public.kaisa_admin_event_schedule_v2(
  p_organization_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_schedule jsonb;
begin
  v_schedule := public.kaisa_admin_event_schedule(p_organization_id);

  return coalesce((
    select jsonb_agg(
      item.value || jsonb_build_object(
        'contact_phone', e.contact_phone,
        'bayanihan_hours', e.bayanihan_hours
      )
      order by item.ordinality
    )
    from jsonb_array_elements(v_schedule) with ordinality as item(value, ordinality)
    join public.kaisa_events e on e.id = (item.value->>'event_id')::uuid
    where exists (
      select 1
      from public.kaisa_event_checkin_sessions s
      where s.event_id = e.id
        and s.organization_id = p_organization_id
    )
  ), '[]'::jsonb);
end;
$$;
revoke all on function public.kaisa_admin_event_schedule_v2(uuid)
  from public, anon;
grant execute on function public.kaisa_admin_event_schedule_v2(uuid)
  to authenticated;
