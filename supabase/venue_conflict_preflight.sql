-- Run as a database administrator before the reservation migration.
select a.id as first_event, b.id as second_event, btrim(a.location) as venue,
       a.starts_at at time zone 'Asia/Manila' as first_start,
       a.ends_at at time zone 'Asia/Manila' as first_end,
       b.starts_at at time zone 'Asia/Manila' as second_start,
       b.ends_at at time zone 'Asia/Manila' as second_end
from public.kaisa_events a
join public.kaisa_events b on a.id < b.id
  and lower(btrim(a.location)) = lower(btrim(b.location))
  and a.starts_at < b.ends_at and b.starts_at < a.ends_at
where a.status='published' and b.status='published'
order by a.starts_at, b.starts_at;
