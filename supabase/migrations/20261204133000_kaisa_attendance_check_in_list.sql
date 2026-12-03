-- Attendance is check-in only. Keep the existing table shape for compatibility
-- with reports while reflecting confirmed check-ins in the registration status.

create or replace function public.kaisa_mark_registration_attended_on_checkin()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.kaisa_event_registrations
  set status = 'attended'
  where event_id = new.event_id
    and user_id = new.user_id
    and status = 'registered';
  return new;
end;
$$;

drop trigger if exists kaisa_mark_registration_attended_on_checkin
  on public.kaisa_event_attendance;
create trigger kaisa_mark_registration_attended_on_checkin
after insert on public.kaisa_event_attendance
for each row
execute function public.kaisa_mark_registration_attended_on_checkin();

update public.kaisa_event_registrations r
set status = 'attended'
where r.status = 'registered'
  and exists (
    select 1
    from public.kaisa_event_attendance a
    where a.event_id = r.event_id
      and a.user_id = r.user_id
  );

create or replace function public.kaisa_scanner_attendance(
  p_event_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_result jsonb;
begin
  if auth.uid() is null
    or not public.kaisa_can_scan_event(p_event_id) then
    raise exception 'KAISA_SCANNER_NOT_AUTHORIZED';
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'resident_id', a.user_id,
        'resident_name', coalesce(
          nullif(btrim(concat_ws(' ', p.first_name, p.last_name)), ''),
          nullif(btrim(p.full_name), ''),
          'KAISA Resident'
        ),
        'resident_email', coalesce(u.email, ''),
        'checked_in_at', a.checked_in_at,
        'status', 'ATTENDED'
      )
      order by a.checked_in_at desc
    ),
    '[]'::jsonb
  )
  into v_result
  from public.kaisa_event_attendance a
  join auth.users u on u.id = a.user_id
  left join public.resident_profiles p on p.user_id = a.user_id
  where a.event_id = p_event_id;

  return v_result;
end;
$$;

revoke all on function public.kaisa_mark_registration_attended_on_checkin(),
  public.kaisa_scanner_attendance(uuid)
  from public, anon;
grant execute on function public.kaisa_scanner_attendance(uuid)
  to authenticated;
