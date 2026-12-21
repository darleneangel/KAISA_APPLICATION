begin;

-- Keep the existing published catalogs and public resident name projection.
-- Use literal tokens so '%' and '_' cannot turn a query into a wildcard.
create or replace function public.kaisa_global_search(p_query text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  query text := btrim(regexp_replace(lower(left(coalesce(p_query, ''), 80)), '[[:space:]]+', ' ', 'g'));
  terms text[] := string_to_array(query, ' ');
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if query = '' then return '[]'::jsonb; end if;

  return (
    with events as (
      select 'event'::text as kind, e.id::text as id, e.title,
        coalesce(e.category, 'Event') || ' · ' || coalesce(e.location, 'Community event') as subtitle,
        case when starts_with(lower(e.title), query) then 0 else 1 end as rank
      from public.kaisa_events e
      where e.status = 'published' and not exists (
        select 1 from unnest(terms) as t(term)
        where strpos(lower(concat_ws(' ', e.title, e.category, e.organization_name, e.location)), t.term) = 0
      )
      order by rank, e.title, e.id limit 8
    ), organizations as (
      select 'organization'::text as kind, o.id::text as id, o.name as title,
        coalesce(o.category, 'Community') || ' · Organization' as subtitle,
        case when starts_with(lower(o.name), query) then 0 else 1 end as rank
      from public.kaisa_organizations o
      where o.status = 'published' and not exists (
        select 1 from unnest(terms) as t(term)
        where strpos(lower(concat_ws(' ', o.name, o.category, o.description, o.location)), t.term) = 0
      )
      order by rank, o.name, o.id limit 8
    ), residents as (
      select 'resident'::text as kind, r.user_id::text as id,
        btrim(concat_ws(' ', r.first_name, r.last_name)) as title,
        'Resident profile'::text as subtitle,
        case when starts_with(lower(coalesce(r.first_name, '')), query) then 0 else 1 end as rank
      from public.resident_profiles r
      where not exists (
        select 1 from unnest(terms) as t(term)
        where strpos(lower(concat_ws(' ', r.first_name, r.last_name)), t.term) = 0
      )
      order by rank, title, r.user_id limit 8
    ), results as (
      select * from events union all select * from organizations union all select * from residents
    )
    select coalesce(jsonb_agg(to_jsonb(r) order by r.rank, r.title, r.id), '[]'::jsonb)
    from results r
  );
end;
$$;

revoke all on function public.kaisa_global_search(text) from public, anon;
grant execute on function public.kaisa_global_search(text) to authenticated;
notify pgrst, 'reload schema';
commit;
