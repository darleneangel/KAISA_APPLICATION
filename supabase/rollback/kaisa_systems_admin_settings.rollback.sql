begin;

drop function if exists public.kaisa_systems_update_settings(text, boolean, boolean, boolean, boolean, boolean, boolean);
drop function if exists public.kaisa_systems_settings_overview();
drop function if exists kaisa_systems_private.systems_update_settings(text, boolean, boolean, boolean, boolean, boolean, boolean);
drop function if exists kaisa_systems_private.systems_settings_overview();
drop trigger if exists kaisa_touch_systems_admin_settings on public.kaisa_systems_admin_settings;
drop function if exists kaisa_systems_private.touch_systems_admin_settings();

do $$
begin
  if exists (
    select 1
    from pg_publication_tables p
    where p.pubname = 'supabase_realtime'
      and p.schemaname = 'public'
      and p.tablename = 'kaisa_systems_admin_settings'
  ) then
    alter publication supabase_realtime drop table public.kaisa_systems_admin_settings;
  end if;
end;
$$;

drop policy if exists kaisa_systems_settings_select on public.kaisa_systems_admin_settings;
drop policy if exists kaisa_systems_settings_insert on public.kaisa_systems_admin_settings;
drop policy if exists kaisa_systems_settings_update on public.kaisa_systems_admin_settings;
drop function if exists kaisa_systems_private.is_systems_admin();
drop table if exists public.kaisa_systems_admin_settings;

notify pgrst, 'reload schema';

commit;
