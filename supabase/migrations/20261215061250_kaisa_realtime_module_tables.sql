begin;

-- Postgres Changes cannot apply row authorization to DELETE events.
-- Publish row-authorized inserts and updates for app-facing tables only.
alter publication supabase_realtime set (publish = 'insert, update');

do $realtime$
declare
  table_name text;
  table_id regclass;
  module_tables constant text[] := array[
    'kaisa_direct_messages',
    'kaisa_entitlements',
    'kaisa_event_attendance',
    'kaisa_event_feedback',
    'kaisa_event_private_reports',
    'kaisa_event_registrations',
    'kaisa_events',
    'kaisa_feed_comments',
    'kaisa_feed_images',
    'kaisa_feed_likes',
    'kaisa_feed_posts',
    'kaisa_friendships',
    'kaisa_notifications',
    'kaisa_org_audit_events',
    'kaisa_org_membership_requirements',
    'kaisa_org_staff_invitations',
    'kaisa_organization_feedback',
    'kaisa_organization_follows',
    'kaisa_organization_memberships',
    'kaisa_organization_profiles',
    'kaisa_organization_proposals',
    'kaisa_organizations',
    'kaisa_resident_certificates',
    'kaisa_saved_events',
    'kaisa_stories',
    'kaisa_user_preferences',
    'resident_profiles'
  ];
begin
  foreach table_name in array module_tables loop
    table_id := to_regclass(format('public.%I', table_name));
    if table_id is null or not exists (
      select 1 from pg_class c
      where c.oid = table_id and c.relkind = 'r' and c.relrowsecurity
        and has_table_privilege('authenticated', c.oid, 'SELECT')
    ) then
      raise exception 'Realtime table must exist with RLS and existing authenticated reads: %', table_name;
    end if;

    if not exists (
      select 1 from pg_publication_tables p
      where p.pubname = 'supabase_realtime' and p.schemaname = 'public'
        and p.tablename = table_name
    ) then
      execute format('alter publication supabase_realtime add table public.%I', table_name);
    end if;
  end loop;
end
$realtime$;

commit;
