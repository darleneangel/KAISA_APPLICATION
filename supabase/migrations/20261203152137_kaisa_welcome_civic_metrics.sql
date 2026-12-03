-- Match public listings to resident imagery without granting base-table access.
create or replace view kaisa_welcome_private.catalog with (security_barrier = true) as
with upcoming as (
  select e.id, e.title, e.organization_name, e.category, e.location, e.starts_at,
         greatest(0, e.capacity - (select count(*) from public.kaisa_event_registrations rr
           where rr.event_id=e.id and rr.status in ('registered','attended'))) as remaining_slots
  from public.kaisa_events e
  where e.status = 'published' and e.starts_at >= now()
  order by e.starts_at, e.id
  limit 6
), organizations as (
  select o.id, o.name, o.category, r.rating, r.ranking_rating, r.rating_count, f.follower_count,
         p.cover_image, p.logo_image,
         (select count(*) from public.kaisa_organization_memberships m
           where m.organization_id=o.id and m.status='approved') as member_count,
         (select count(distinct s.event_id) from public.kaisa_event_checkin_sessions s
           join public.kaisa_events e on e.id=s.event_id and e.status='published'
           where s.organization_id=o.id) as initiative_count
  from public.kaisa_organizations o
  left join public.kaisa_organization_profiles p on p.organization_id = o.id
  cross join lateral (
    select round(avg(feedback.rating), 1) as rating,
           count(*) as rating_count,
           avg(feedback.rating) as ranking_rating
    from public.kaisa_organization_feedback feedback
    where feedback.organization_id = o.id
  ) r
  cross join lateral (
    select count(*) as follower_count
    from public.kaisa_organization_follows follows
    where follows.organization_id = o.id
  ) f
  where o.status = 'published'
), rated as (
  select name, category, rating, rating_count, follower_count, cover_image, logo_image, member_count, initiative_count, id, ranking_rating
  from organizations
  where rating_count > 0
  order by ranking_rating desc, rating_count desc, follower_count desc, name, id
  limit 5
), followed as (
  select name, category, rating, rating_count, follower_count, cover_image, logo_image, member_count, initiative_count, id, ranking_rating
  from organizations
  where follower_count > 0
  order by follower_count desc, rating_count desc, ranking_rating desc nulls last, name, id
  limit 5
)
select jsonb_build_object(
  'metrics', jsonb_build_object(
    'published_events', (select count(*) from public.kaisa_events where status='published'),
    'published_organizations', (select count(*) from public.kaisa_organizations where status='published'),
    'confirmed_check_ins', (select count(*) from public.kaisa_event_attendance a
      join public.kaisa_events e on e.id=a.event_id and e.status='published')
  ),
  'events', coalesce((
    select jsonb_agg(to_jsonb(e) order by e.starts_at, e.title)
    from upcoming e
  ), '[]'::jsonb),
  'top_rated', coalesce((
    select jsonb_agg(to_jsonb(r) - 'id' - 'ranking_rating' order by r.ranking_rating desc, r.rating_count desc, r.follower_count desc, r.name, r.id)
    from rated r
  ), '[]'::jsonb),
  'most_followed', coalesce((
    select jsonb_agg(to_jsonb(f) - 'id' - 'ranking_rating' order by f.follower_count desc, f.rating_count desc, f.ranking_rating desc nulls last, f.name, f.id)
    from followed f
  ), '[]'::jsonb)
) as payload;
