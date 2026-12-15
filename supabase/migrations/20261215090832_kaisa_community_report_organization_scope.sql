begin;
CREATE OR REPLACE FUNCTION public.kaisa_community_report_scope(p_from date, p_to date, p_organization_id uuid, p_category text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 ), r as (select * from residents),
 o as (
 select * from orgs
 where (p_organization_id is null or id=p_organization_id)
 and (p_category is null or category=p_category)
 ), scoped_events as (
 select e.*,
 case when e.status = 'cancelled' then 'Cancelled'
      when e.status <> 'published' then initcap(e.status)
      when e.ends_at <= statement_timestamp() then 'Completed'
      when e.starts_at <= statement_timestamp() then 'Ongoing'
      else 'Upcoming' end as schedule_status
 from public.kaisa_events e
 where (p_organization_id is null and p_category is null)
 or exists (select 1 from public.kaisa_event_checkin_sessions s join o on o.id=s.organization_id where s.event_id=e.id)
 ), members as (
 select distinct m.organization_id,m.user_id
 from public.kaisa_organization_memberships m join o on o.id=m.organization_id
 where m.status='approved'
 ), registrations as (
 select distinct g.event_id,g.user_id
 from public.kaisa_event_registrations g join scoped_events e on e.id=g.event_id
 where g.registered_at>=lo and g.registered_at<hi and g.status in ('registered', 'attended')
 ), attendance as (
 select distinct a.event_id,a.user_id
 from public.kaisa_event_attendance a join scoped_events e on e.id=a.event_id
 where a.checked_in_at>=lo and a.checked_in_at<hi
 ), certificates as (
 select c.id from public.kaisa_resident_certificates c
 where c.issued_at>=lo and c.issued_at<hi
 and ((p_organization_id is null and p_category is null)
      or exists (select 1 from scoped_events e where e.id=c.event_id))
 ),
 activity as (
 select h.created_at,'Registry record changes' label from kaisa_monitoring_private.organization_record_audit h join o on o.id=h.organization_id
 union all select h.created_at,'Publication status changes' from kaisa_monitoring_private.organization_status_history h join o on o.id=h.organization_id
 union all select h.created_at,'Representative assignment actions' from kaisa_monitoring_private.admin_assignment_history h join o on o.id=h.organization_id
 union all
 select r.reviewed_at,'Identity verification decisions' from public.kaisa_identity_requests r
 where p_organization_id is null and p_category is null and r.status in ('approved','rejected')
 ), months as (select generate_series(date_trunc('month',p_from::timestamp),date_trunc('month',p_to::timestamp),interval '1 month') AS report_month),
 groups as (
 select 'Resident tiers' section,case when tier2 then 'Tier 2' else 'No Tier 2 entitlement' end label,count(*) n from r group by 2
 union all select 'Barangay distribution',barangay,count(*) from r group by barangay
 union all select 'Organization categories',category,count(*) from o group by category
 union all select 'Publication status',status,count(*) from o group by status
 union all select 'Representative coverage',case when assigned then 'Assigned' else 'Unassigned' end,count(*) from o group by 2
 union all select 'New resident profiles by month',to_char(m.report_month,'YYYY-MM'),count(r.created_at) from months m left join r on r.created_at>=lo and r.created_at<hi and date_trunc('month',r.created_at at time zone 'Asia/Manila')=m.report_month group by m.report_month
 union all select 'New organizations by month',to_char(m.report_month,'YYYY-MM'),count(o.created_at) from months m left join o on o.created_at>=lo and o.created_at<hi and date_trunc('month',o.created_at at time zone 'Asia/Manila')=m.report_month group by m.report_month
 union all select 'Event status in period',e.schedule_status,count(*) from scoped_events e where e.starts_at>=lo and e.starts_at<hi and e.status<>'draft' group by e.schedule_status
 union all select 'Administrative activity',label,count(*) from activity where created_at>=lo and created_at<hi group by label
 ) select jsonb_build_object(
 'generated_at',now(),'from',p_from,'to',p_to,'organization_id',p_organization_id,'organization_name',(select name from public.kaisa_organizations where id=p_organization_id),
 'organizations',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name) order by name,id),'[]'::jsonb) from public.kaisa_organizations),
 'scope_ids',(select coalesce(jsonb_agg(id),'[]'::jsonb) from o),'category',p_category,
 
 'categories',(select coalesce(jsonb_agg(distinct category order by category),'[]'::jsonb) from orgs),
 'metrics',jsonb_build_object(
 'Approved memberships',(select count(*) from members),
 'Events in period',(select count(*) from scoped_events where starts_at>=lo and starts_at<hi and status<>'draft'),
 'Active registrations in period',(select count(*) from registrations),
 'Attendance records in period',(select count(*) from attendance),
 'Unique attendees in period',(select count(distinct user_id) from attendance),
 'Certificates issued in period',(select count(*) from certificates),'Resident profiles',(select count(*) from r),'Tier 2 residents',(select count(*) from r where tier2),'Registered organizations',(select count(*) from o),'Organizations with assigned admin',(select count(*) from o where assigned),'New resident profiles in period',(select count(*) from r where created_at>=lo and created_at<hi),'New organizations in period',(select count(*) from o where created_at>=lo and created_at<hi)),
 'groups',(select coalesce(jsonb_agg(jsonb_build_object('section',section,'label',label,'count',n) order by section,label),'[]'::jsonb) from groups)));
end $function$;

revoke all on function public.kaisa_community_report_scope(date,date,uuid,text) from public,anon,authenticated;
grant execute on function public.kaisa_community_report_scope(date,date,uuid,text) to authenticated;
notify pgrst,'reload schema';
commit;
