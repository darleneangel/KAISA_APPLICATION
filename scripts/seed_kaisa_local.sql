-- Run through seed_kaisa_local.mjs against an isolated Supabase container.
-- Deterministic IDs and the auth app_metadata marker identify fixtures.
begin;
set local search_path = public, extensions, pg_catalog;
select pg_advisory_xact_lock(hashtext('kaisa.local.organization.fixtures'));

create temporary table local_orgs on commit drop as
select *, ('c4211000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid as id
from (values
  (1, 'Canacao Bay Stewardship Circle', 'Environment', 'San Roque shoreline, Cavite City',
   'Neighbors coordinate shoreline cleanups and teach households how to sort recyclable waste.',
   'stitch-organization-coast.jpg', 'Shoreline Waste Survey', 'Coastal Cleanup and Sorting Workshop'),
  (2, 'Caridad Wellness Neighbors', 'Health', 'Caridad Covered Court, Cavite City',
   'Volunteers organize preventive health talks and help residents navigate barangay wellness services.',
   'stitch-feed-health.jpg', 'Community Wellness Orientation', 'Family Wellness Information Day'),
  (3, 'Sining ng San Antonio Collective', 'Arts & Culture', 'Samonte Park, Cavite City',
   'Local artists and youth mentors document neighborhood stories and host public heritage workshops.',
   'stitch-organization-mural.jpg', 'Cavite Heritage Sketchwalk', 'Community Art and Oral History Workshop')
) as fixture(n, name, category, location, description, cover, past_title, next_title);

create temporary table local_people on commit drop as
select *, ('c4212000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid as id,
  'kaisa-local-' || username || '@example.com' as email
from (values
  (1, 1, 'marisol', 'Marisol', 'Rivera', 'Admin'),
  (2, 2, 'leandro', 'Leandro', 'Flores', 'Admin'),
  (3, 3, 'ina', 'Ina', 'Mercado', 'Admin'),
  (4, 1, 'felix', 'Felix', 'Abad', 'Member'),
  (5, 2, 'celina', 'Celina', 'Ramos', 'Member'),
  (6, 3, 'mateo', 'Mateo', 'Reyes', 'Member'),
  (7, 1, 'adela', 'Adela', 'Manalo', 'Member'),
  (8, 2, 'nico', 'Nico', 'Valdez', 'Member'),
  (9, 3, 'luz', 'Luz', 'Santos', 'Member')
) as fixture(n, org, username, first_name, last_name, role);

do $$
begin
  if exists (
    select 1 from auth.users u join local_people p on u.id = p.id or lower(u.email) = p.email
    where u.id <> p.id or u.email <> p.email
      or u.raw_app_meta_data->>'kaisa_fixture' is distinct from 'local_organizations_v1'
  ) or exists (
    select 1 from public.kaisa_organizations o join local_orgs f on o.id = f.id or lower(o.name) = lower(f.name)
    where o.id <> f.id or o.name <> f.name
  ) then
    raise exception 'A fixture identifier conflicts with an existing account or organization';
  end if;
end;
$$;

insert into auth.users (id, instance_id, aud, role, email, encrypted_password,
  email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
  confirmation_token, recovery_token, email_change_token_new, email_change)
select id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
  email, crypt(:'kaisa_seed_password', gen_salt('bf', 10)), now(),
  '{"provider":"email","providers":["email"],"kaisa_fixture":"local_organizations_v1"}'::jsonb,
  jsonb_build_object('full_name', concat_ws(' ', first_name, last_name)), now(), now(), '', '', '', ''
from local_people on conflict (id) do nothing;

insert into auth.identities (provider_id, user_id, identity_data, provider, created_at, updated_at)
select p.id::text, p.id, jsonb_build_object('sub', p.id::text, 'email', p.email, 'email_verified', true),
  'email', now(), now()
from local_people p on conflict (provider_id, provider) do nothing;

insert into public.resident_profiles (user_id, first_name, last_name, full_name,
  province, city_municipality, barangay, zip_code, profile_completed)
select p.id, p.first_name, p.last_name, concat_ws(' ', p.first_name, p.last_name),
  'Cavite', 'Cavite City', (array['San Roque','Caridad','San Antonio'])[p.org], '4100', true
from local_people p
on conflict (user_id) do update set first_name = excluded.first_name, last_name = excluded.last_name,
  full_name = excluded.full_name, province = excluded.province, city_municipality = excluded.city_municipality,
  barangay = excluded.barangay, zip_code = excluded.zip_code, profile_completed = true;

insert into public.kaisa_entitlements (user_id, tier, is_super_admin, approved_at)
select id, 2, false, now() from local_people
on conflict (user_id) do update set tier = 2, approved_at = coalesce(kaisa_entitlements.approved_at, excluded.approved_at)
where not kaisa_entitlements.is_super_admin;

insert into public.kaisa_organizations (id, name, category, description, location, mission, contact_email, status)
select id, name, category, description, location, 'Connect Cavite City residents with practical volunteer opportunities.',
  'kaisa-local-office-' || n || '@example.com', 'published'
from local_orgs on conflict (id) do nothing;

insert into public.kaisa_organization_profiles (organization_id, cover_image, logo_image)
select id, 'assets/images/cavite/' || cover, 'assets/images/cavite/' || cover
from local_orgs on conflict (organization_id) do nothing;

insert into public.kaisa_organization_memberships (organization_id, user_id, role, status, reviewed_at)
select o.id, p.id, p.role, 'approved', now()
from local_people p join local_orgs o on o.n = p.org
on conflict (organization_id, user_id) do nothing;

create temporary table local_events on commit drop as
select o.id as org_id, o.n as org, o.name, o.category, o.location, k.historical,
  ('c4213000-0000-4000-8000-' || lpad((o.n * 10 + k.slot)::text, 12, '0'))::uuid as id,
  case when k.historical then o.past_title else o.next_title end as title,
  (((now() at time zone 'Asia/Manila')::date + k.day_offset + o.n) + time '09:00') at time zone 'Asia/Manila' as starts
from local_orgs o cross join (values (1, true, -24), (2, false, 7)) k(slot, historical, day_offset);

do $$
begin
  if exists (select 1 from public.kaisa_events e join local_events f on f.id=e.id
    where e.title<>f.title or e.organization_name<>f.name) then
    raise exception 'A fixture event ID conflicts with an existing event';
  end if;
end;
$$;

-- Import historical fixtures only. The scheduling trigger is enabled again
-- before upcoming events and before this transaction can become visible.
alter table public.kaisa_events disable trigger kaisa_event_manila_schedule;
insert into public.kaisa_events (id, title, organization_name, category, description, location,
  starts_at, ends_at, capacity, status, registration_mode, registration_opens_at, registration_closes_at, created_at)
select id, title, name, category, 'A guided volunteer activity for Cavite City residents.', location,
  starts, starts + interval '2 hours', 40, 'published', 'instant', starts - interval '10 days',
  starts - interval '1 hour', starts - interval '12 days'
from local_events where historical and not exists (select 1 from public.kaisa_events e where e.id = local_events.id);
alter table public.kaisa_events enable trigger kaisa_event_manila_schedule;

insert into public.kaisa_events (id, title, organization_name, category, description, location,
  starts_at, ends_at, capacity, status, registration_mode, registration_opens_at, registration_closes_at)
select id, title, name, category, 'Learn alongside neighborhood volunteers in a two-hour community activity.', location,
  starts, starts + interval '2 hours', 40, 'published', 'instant', now(), starts - interval '1 hour'
from local_events where not historical and not exists (select 1 from public.kaisa_events e where e.id = local_events.id);

insert into public.kaisa_event_checkin_sessions (event_id, organization_id, opens_at, closes_at, active)
select e.id, f.org_id, e.starts_at, e.ends_at, false
from local_events f join public.kaisa_events e on e.id = f.id on conflict (event_id) do nothing;

insert into public.kaisa_event_registrations (event_id, user_id, status, registered_at)
select e.id, p.id, case when f.historical then 'attended' else 'registered' end,
  case when f.historical then e.starts_at - interval '2 days' else e.created_at end
from local_events f join public.kaisa_events e on e.id = f.id
join local_people p on p.org = f.org and p.role = 'Member'
on conflict (event_id, user_id) do nothing;

insert into public.kaisa_event_attendance (event_id, user_id, checked_in_at, checked_out_at, checked_in_by, checked_out_by)
select e.id, p.id, e.starts_at + interval '5 minutes', e.ends_at, admin.id, admin.id
from local_events f join public.kaisa_events e on e.id = f.id
join local_people p on p.org = f.org and p.role = 'Member'
join local_people admin on admin.org = f.org and admin.role = 'Admin'
where f.historical on conflict (event_id, user_id) do nothing;

insert into public.kaisa_event_feedback (event_id, user_id, rating, feedback, created_at)
select e.id, p.id, case when p.n < 7 then 5 else 4 end,
  case when p.n < 7 then 'The activity was well organized and the instructions were clear.'
    else 'The team was welcoming. A longer orientation would help first-time volunteers.' end,
  e.ends_at + interval '1 day'
from local_events f join public.kaisa_events e on e.id = f.id
join local_people p on p.org = f.org and p.role = 'Member'
where f.historical on conflict (event_id, user_id) do nothing;

commit;
