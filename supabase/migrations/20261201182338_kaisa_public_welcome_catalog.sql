-- Publish only fields needed by the signed-out welcome page.
create schema if not exists kaisa_welcome_private;
revoke all on schema kaisa_welcome_private from public, anon, authenticated;
grant usage on schema kaisa_welcome_private to anon, authenticated;

-- This owner-rights view is intentionally outside the exposed API schemas.
-- Base-table policies still apply to all direct access.
create view kaisa_welcome_private.catalog with (security_barrier = true) as
with upcoming as (
  select e.title, e.organization_name, e.category, e.location, e.starts_at
  from public.kaisa_events e
  where e.status = 'published' and e.starts_at >= now()
  order by e.starts_at, e.id
  limit 6
), organizations as (
  select o.id, o.name, o.category, r.rating, r.ranking_rating, r.rating_count, f.follower_count
  from public.kaisa_organizations o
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
  select name, category, rating, rating_count, follower_count, id, ranking_rating
  from organizations
  where rating_count > 0
  order by ranking_rating desc, rating_count desc, follower_count desc, name, id
  limit 5
), followed as (
  select name, category, rating, rating_count, follower_count, id, ranking_rating
  from organizations
  where follower_count > 0
  order by follower_count desc, rating_count desc, ranking_rating desc nulls last, name, id
  limit 5
)
select jsonb_build_object(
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

revoke all on kaisa_welcome_private.catalog from public, anon, authenticated;
grant select on kaisa_welcome_private.catalog to anon, authenticated;

create function public.kaisa_public_welcome_catalog()
returns jsonb
language sql stable security invoker set search_path = ''
return (select catalog.payload from kaisa_welcome_private.catalog);

revoke all on function public.kaisa_public_welcome_catalog() from public;
grant execute on function public.kaisa_public_welcome_catalog() to anon, authenticated;
