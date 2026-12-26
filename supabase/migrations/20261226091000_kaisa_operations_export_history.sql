begin;
create table kaisa_monitoring_private.operations_exports(
  id uuid primary key default gen_random_uuid(),
  actor_id uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  title text not null check(length(btrim(title)) between 1 and 200),
  type text not null check(type in ('Organization Activity Report','Event Summary Report',
    'Resident Participation Report','Community Engagement Report','Official Announcements Report')),
  period text not null check(length(period) between 1 and 200),
  format text not null check(format in ('PDF','CSV'))
);
alter table kaisa_monitoring_private.operations_exports enable row level security;
revoke all on kaisa_monitoring_private.operations_exports from public,anon,authenticated;
create function public.kaisa_operations_record_export(p_title text,p_type text,p_period text,p_format text)
returns void language plpgsql security definer set search_path='' as $$
begin
  perform kaisa_monitoring_private.require_operations_moderation();
  insert into kaisa_monitoring_private.operations_exports(actor_id,title,type,period,format)
    values(auth.uid(),btrim(p_title),p_type,p_period,p_format);
end $$;
create function public.kaisa_operations_export_history()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  perform kaisa_monitoring_private.require_operations_moderation();
  return (select coalesce(jsonb_agg(jsonb_build_object(
    'title',e.title,'type',e.type,'period',e.period,'format',e.format,'created_at',e.created_at,
    'administrator',coalesce(nullif(btrim(u.raw_user_meta_data->>'full_name'),''),'Operations Administrator')
  ) order by e.created_at desc,e.id desc),'[]'::jsonb)
  from kaisa_monitoring_private.operations_exports e left join auth.users u on u.id=e.actor_id);
end $$;
revoke all on function public.kaisa_operations_export_history(),public.kaisa_operations_record_export(text,text,text,text) from public,anon;
grant execute on function public.kaisa_operations_export_history(),public.kaisa_operations_record_export(text,text,text,text) to authenticated;
commit;
