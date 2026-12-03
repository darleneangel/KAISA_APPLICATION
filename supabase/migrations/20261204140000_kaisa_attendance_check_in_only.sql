-- Retain historical check-out fields for reports, but reject all new or
-- modified check-out timestamps. Scanning is now check-in only.

create or replace function public.kaisa_prevent_attendance_checkout()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' and new.checked_out_at is not null then
    raise exception 'KAISA_CHECK_IN_ONLY';
  end if;
  if tg_op = 'UPDATE' then
    if new.checked_out_at is distinct from old.checked_out_at then
      raise exception 'KAISA_CHECK_IN_ONLY';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists kaisa_attendance_check_in_only
  on public.kaisa_event_attendance;
create trigger kaisa_attendance_check_in_only
before insert or update on public.kaisa_event_attendance
for each row
execute function public.kaisa_prevent_attendance_checkout();

revoke all on function public.kaisa_prevent_attendance_checkout()
  from public, anon;
grant execute on function public.kaisa_prevent_attendance_checkout()
  to authenticated;
