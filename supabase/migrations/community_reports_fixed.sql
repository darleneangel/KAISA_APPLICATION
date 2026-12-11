begin;
create or replace function kaisa_monitoring_private.community_report(p_from date,p_to date,p_barangay text,p_category text)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare lo timestamptz; hi timestamptz;
begin
 perform kaisa_monitoring_private.require_community_assignments();
 if p_from is null or p_to is null or p_to<p_from or p_to-p_from>366 then raise exception 'Choose a date range of at most 367 days'; end if;
 lo:=p_from::timestamp at time zone 'Asia/Manila'; hi:=(p_to+1)::timestamp at time zone 'Asia/Manila';
 return (with residents as (
 select r.created_at,coalesce(nullif(btrim(r.barangay),''),'Not recorded') barangay,
 exists(select 1 from public.kaisa_entitlements e where e.user_id=r.user_id and e.tier=2) tier2
 from public.resident_profiles r join auth.users u on u.id=r.user_id
 where u.deleted_at is null and coalesce(u.raw_app_meta_data->>'is_super_admin','false')<>'true'
 ), orgs as (
 select o.id,o.created_at,coalesce(nullif(btrim(o.category),''),'Uncategorized') category,coalesce(o.status,'unknown') status,
 exists(select 1 from public.kaisa_organization_memberships m where m.organization_id=o.id and m.role='Admin' and m.status='approved') assigned
 from public.kaisa_organizations o
 ), r as (select * from residents where p_barangay is null or barangay=p_barangay),
 o as (select * from orgs where p_category is null or category=p_category),
 activity as (
 select created_at,'Registry record changes' label from kaisa_monitoring_private.organization_record_audit
 union all select created_at,'Publication status changes' from kaisa_monitoring_private.organization_status_history
 union all select created_at,'Representative assignment actions' from kaisa_monitoring_private.admin_assignment_history
 ), months as (select generate_series(date_trunc('month',p_from::timestamp),date_trunc('month',p_to::timestamp),interval '1 month') AS report_month),
 groups as (
 select 'Resident tiers' section,case when tier2 then 'Tier 2' else 'No Tier 2 entitlement' end label,count(*) n from r group by 2
 union all select 'Barangay distribution',barangay,count(*) from r group by barangay
 union all select 'Organization categories',category,count(*) from o group by category
 union all select 'Publication status',status,count(*) from o group by status
 union all select 'Representative coverage',case when assigned then 'Assigned' else 'Unassigned' end,count(*) from o group by 2
 union all select 'New resident profiles by month',to_char(m.report_month,'YYYY-MM'),count(r.created_at) from months m left join r on r.created_at>=lo and r.created_at<hi and date_trunc('month',r.created_at at time zone 'Asia/Manila')=m.report_month group by m.report_month
 union all select 'New organizations by month',to_char(m.report_month,'YYYY-MM'),count(o.created_at) from months m left join o on o.created_at>=lo and o.created_at<hi and date_trunc('month',o.created_at at time zone 'Asia/Manila')=m.report_month group by m.report_month
 union all select 'Administrative activity',label,count(*) from activity where created_at>=lo and created_at<hi group by label
 ) select jsonb_build_object(
 'generated_at',now(),'from',p_from,'to',p_to,'barangay',p_barangay,'category',p_category,
 'barangays',(select coalesce(jsonb_agg(distinct barangay order by barangay),'[]'::jsonb) from residents),
 'categories',(select coalesce(jsonb_agg(distinct category order by category),'[]'::jsonb) from orgs),
 'metrics',jsonb_build_object('Resident profiles',(select count(*) from r),'Tier 2 residents',(select count(*) from r where tier2),'Registered organizations',(select count(*) from o),'Organizations with assigned admin',(select count(*) from o where assigned),'New resident profiles in period',(select count(*) from r where created_at>=lo and created_at<hi),'New organizations in period',(select count(*) from o where created_at>=lo and created_at<hi)),
 'groups',(select coalesce(jsonb_agg(jsonb_build_object('section',section,'label',label,'count',n) order by section,label),'[]'::jsonb) from groups)));
end $$;
create or replace function public.kaisa_community_report(p_from date,p_to date,p_barangay text,p_category text)
returns jsonb language sql stable security invoker set search_path='' as $$
 select kaisa_monitoring_private.community_report(p_from,p_to,p_barangay,p_category);
$$;
revoke all on function kaisa_monitoring_private.community_report(date,date,text,text),public.kaisa_community_report(date,date,text,text) from public,anon,authenticated;
grant usage on schema kaisa_monitoring_private to authenticated;
grant execute on function kaisa_monitoring_private.community_report(date,date,text,text),public.kaisa_community_report(date,date,text,text) to authenticated;
notify pgrst,'reload schema';
commit;
