begin;

create table if not exists kaisa_monitoring_private.identity_review_metadata (
  request_id uuid primary key references public.kaisa_identity_requests(id) on delete cascade,
  reason_code text,
  remarks text
);
alter table kaisa_monitoring_private.identity_review_metadata enable row level security;
revoke all on kaisa_monitoring_private.identity_review_metadata from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.kaisa_notify_activity()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_title text; v_path text; v_kind text; v_actor uuid; v_recipient uuid;
  v_body text := ''; v_event record; v_org_name text;
begin
 if TG_TABLE_NAME='kaisa_direct_messages' and TG_OP='INSERT' then
   v_recipient:=new.recipient_id; v_actor:=new.sender_id; v_kind:='message';
   v_title:='New message'; v_body:=left(new.body,150); v_path:='/resident/messages/'||new.sender_id::text;
 elsif TG_TABLE_NAME='kaisa_feed_likes' and TG_OP='INSERT' then
   select author_id into v_recipient from public.kaisa_feed_posts where id=new.post_id;
   v_actor:=new.user_id; v_kind:='like'; v_title:='Someone liked your post'; v_path:='/resident/feed';
   select 'Post: '||left(body,150) into v_body from public.kaisa_feed_posts where id=new.post_id;
 elsif TG_TABLE_NAME='kaisa_feed_comments' and TG_OP='INSERT' then
   select author_id into v_recipient from public.kaisa_feed_posts where id=new.post_id;
   v_actor:=new.author_id; v_kind:='comment'; v_title:='New comment on your post'; v_path:='/resident/feed';
   select 'Post: '||left(body,150) into v_body from public.kaisa_feed_posts where id=new.post_id;
 elsif TG_TABLE_NAME='kaisa_event_registrations' and (TG_OP='INSERT' or (TG_OP='UPDATE' and old.status is distinct from new.status)) then
   v_recipient:=new.user_id; v_actor:=null; v_kind:='event';
   v_title:=case new.status when 'registered' then 'Event registration confirmed' when 'attended' then 'Attendance confirmed' when 'cancelled' then 'Event registration cancelled' else 'Event registration updated' end;
   v_path:='/resident/my-events';
   select title, organization_name, location, starts_at, ends_at into v_event from public.kaisa_events where id=new.event_id;
   if found then
     v_title:=v_title||': '||coalesce(v_event.title,'Event');
     v_body:=concat_ws(E'\n', 'Event: '||v_event.title, 'Organizer: '||nullif(v_event.organization_name,''), 'Starts: '||to_char(v_event.starts_at at time zone 'Asia/Manila','FMMonth DD, YYYY HH12:MI AM')||' PHT', 'Ends: '||to_char(v_event.ends_at at time zone 'Asia/Manila','FMMonth DD, YYYY HH12:MI AM')||' PHT', 'Venue: '||nullif(v_event.location,''), 'Registration status: '||new.status);
   else v_body:='Registration status: '||new.status; end if;
 elsif TG_TABLE_NAME='kaisa_organization_memberships' and (TG_OP='INSERT' or (TG_OP='UPDATE' and old.status is distinct from new.status)) then
   v_recipient:=new.user_id; v_actor:=null; v_kind:='organization';
   v_title:=case new.status when 'pending' then 'Membership request submitted' when 'approved' then 'Membership approved' when 'rejected' then 'Membership request declined' else 'Membership request updated' end;
   v_path:='/resident/my-organizations';
   select name into v_org_name from public.kaisa_organizations where id=new.organization_id;
   if v_org_name is not null then v_title:=v_title||': '||v_org_name; end if;
   v_body:=concat_ws(E'\n', 'Organization: '||v_org_name, 'Membership status: '||new.status);
 elsif TG_TABLE_NAME='kaisa_organization_proposals' and (TG_OP='INSERT' or (TG_OP='UPDATE' and old.status is distinct from new.status)) then
   v_recipient:=new.requester_id; v_actor:=null; v_kind:='organization';
   v_title:=case new.status when 'pending' then 'Organization proposal submitted' when 'approved' then 'Organization proposal approved' else 'Organization proposal updated' end;
   v_path:='/resident/organizations'; v_body:='Proposal status: '||new.status;
 elsif TG_TABLE_NAME='kaisa_identity_requests' and (TG_OP='INSERT' or (TG_OP='UPDATE' and old.status is distinct from new.status)) then
   v_recipient:=new.user_id; v_actor:=null; v_kind:='verification';
   v_title:=case new.status when 'pending' then 'Verification submitted' when 'approved' then 'Identity verification approved' when 'rejected' then 'Identity verification rejected' else 'Verification status updated' end;
   v_path:='/resident/verification-status'; v_body:=case when new.status='rejected' and nullif(btrim(new.review_note),'') is not null
      then left(new.review_note,500) else 'Identity verification status: '||new.status end;
 else return new;
 end if;
 if v_recipient is not null and (v_actor is null or v_actor<>v_recipient) then
   insert into public.kaisa_notifications(recipient_id,actor_id,kind,title,body,target_path)
   values(v_recipient,v_actor,v_kind,v_title,coalesce(v_body,''),v_path);
 end if;
 return new;
end $function$;

CREATE OR REPLACE FUNCTION kaisa_monitoring_private.resident_directory()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform kaisa_monitoring_private.require_community_assignments();
 return (select coalesce(jsonb_agg(to_jsonb(t) order by t.name,t.id),'[]'::jsonb) from (
 select u.id, coalesce(nullif(btrim(r.full_name),''),'Profile not completed') as name,
 u.email, u.created_at as registered_at, coalesce(r.profile_completed,false) as profile_completed,
 coalesce(e.tier,1) as tier,
 coalesce(q.status,'No application') as verification,
 case when u.banned_until > now() then 'Restricted' when u.email_confirmed_at is null then 'Email unconfirmed' else 'Active' end as account,
 coalesce((select jsonb_agg(jsonb_build_object('name',o.name,'role',m.role,'status',o.status) order by o.name) from public.kaisa_organization_memberships m join public.kaisa_organizations o on o.id=m.organization_id where m.user_id=u.id and m.status='approved'),'[]'::jsonb) as memberships
 from auth.users u left join public.resident_profiles r on r.user_id=u.id
 left join public.kaisa_entitlements e on e.user_id=u.id
 left join lateral (select i.status from public.kaisa_identity_requests i where i.user_id=u.id order by i.submitted_at desc nulls last,i.id desc limit 1) q on true
 where u.deleted_at is null and coalesce(u.raw_app_meta_data->>'is_super_admin','false') <> 'true' and not coalesce(e.is_super_admin,false)
 ) t);
end; $function$;

create or replace function public.kaisa_community_verification_records(p_pending boolean default false)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform kaisa_monitoring_private.require_community_assignments();
  return (
    select coalesce(jsonb_agg(to_jsonb(item) order by item.submitted_at desc, item.id desc), '[]'::jsonb)
    from (
      select r.id, r.id_type, r.status, r.submitted_at, r.reviewed_at,
        metadata.reason_code as review_reason_code, r.review_note,
        metadata.remarks as review_remarks, r.reviewed_by,
        coalesce(nullif(btrim(resident.full_name), ''), 'Name unavailable') as resident,
        coalesce(nullif(btrim(reviewer.full_name), ''), reviewer_account.email) as reviewer
      from public.kaisa_identity_requests r
      left join kaisa_monitoring_private.identity_review_metadata metadata on metadata.request_id = r.id
      left join public.resident_profiles resident on resident.user_id = r.user_id
      left join public.resident_profiles reviewer on reviewer.user_id = r.reviewed_by
      left join auth.users reviewer_account on reviewer_account.id = r.reviewed_by
      where case when p_pending then r.status = 'pending' else r.status in ('approved', 'rejected') end
    ) item
  );
end;
$$;

create or replace function public.kaisa_community_verification_evidence(p_request_id uuid)
returns text
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_path text;
begin
  perform kaisa_monitoring_private.require_community_assignments();
  select r.id_path into v_path
  from public.kaisa_identity_requests r
  where r.id = p_request_id and r.status = 'pending';
  if not found then
    raise exception 'Pending request unavailable.' using errcode = '22023';
  end if;
  return v_path;
end;
$$;

create or replace function kaisa_monitoring_private.may_read_pending_identity_evidence(p_path text)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform kaisa_monitoring_private.require_community_assignments();
  return exists (
    select 1 from public.kaisa_identity_requests r
    where r.id_path = p_path and r.status = 'pending'
  );
exception when insufficient_privilege then
  return false;
end;
$$;

revoke all on function public.kaisa_community_verification_evidence(uuid) from public, anon, authenticated;
revoke all on function kaisa_monitoring_private.may_read_pending_identity_evidence(text) from public, anon, authenticated;
grant execute on function public.kaisa_community_verification_evidence(uuid) to authenticated;
grant execute on function kaisa_monitoring_private.may_read_pending_identity_evidence(text) to authenticated;

create policy kaisa_community_pending_identity_evidence on storage.objects
for select to authenticated
using (
  bucket_id = 'kaisa-identity'
  and kaisa_monitoring_private.may_read_pending_identity_evidence(name)
);

create or replace function public.kaisa_community_decide_identity(
  p_request_id uuid,
  p_approve boolean,
  p_reason_code text default null,
  p_other text default null,
  p_remarks text default null
) returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_reason text;
  v_target uuid;
  v_remarks text := nullif(btrim(p_remarks), '');
begin
  perform kaisa_monitoring_private.require_community_assignments();
  if p_approve is null or length(coalesce(v_remarks,'')) > 400 then
    raise exception 'Invalid verification decision or remarks.' using errcode = '22023';
  end if;
  if not p_approve then
    v_reason := case p_reason_code
      when 'invalid_document' then 'Invalid or unsupported identification document'
      when 'expired_document' then 'Expired identification document'
      when 'unreadable_document' then 'Blurry or unreadable document'
      when 'incomplete_document' then 'Incomplete identification document'
      when 'information_mismatch' then 'Personal information mismatch'
      when 'insufficient_information' then 'Insufficient supporting information'
      when 'identity_unverified' then 'Unable to verify identity'
      when 'residency_unverified' then 'Unable to verify residency'
      when 'duplicate_request' then 'Duplicate verification request'
      when 'other' then nullif(btrim(p_other), '')
    end;
    if v_reason is null or length(v_reason) > 400 then
      raise exception 'Select a valid disapproval reason and specify it if needed.' using errcode = '22023';
    end if;
  end if;

  -- Serialize decision attempts before writing the reviewer-only metadata.
  select user_id into v_target from public.kaisa_identity_requests
  where id = p_request_id and status = 'pending'
  for update;
  if not found then
    raise exception 'The request has already been reviewed or is unavailable.' using errcode = '22023';
  end if;
  insert into kaisa_monitoring_private.identity_review_metadata(request_id, reason_code, remarks)
  values(p_request_id, case when p_approve then null else p_reason_code end, v_remarks);
  update public.kaisa_identity_requests
  set status = case when p_approve then 'approved' else 'rejected' end,
      reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_reason
  where id = p_request_id;

  if p_approve then
    insert into public.kaisa_entitlements(user_id, tier, approved_at, approved_by)
    values(v_target, 2, now(), auth.uid())
    on conflict (user_id) do update
    set tier = excluded.tier, approved_at = excluded.approved_at,
        approved_by = excluded.approved_by;
  end if;
end;
$$;

revoke all on function public.kaisa_community_verification_records(boolean) from public, anon, authenticated;
revoke all on function public.kaisa_community_decide_identity(uuid,boolean,text,text,text) from public, anon, authenticated;
grant execute on function public.kaisa_community_verification_records(boolean) to authenticated;
grant execute on function public.kaisa_community_decide_identity(uuid,boolean,text,text,text) to authenticated;

CREATE OR REPLACE FUNCTION kaisa_monitoring_private.community_audit_feed(p_offset integer, p_module text, p_query text, p_days integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 perform kaisa_monitoring_private.require_community_assignments();
 if p_offset is null or p_offset<0 or p_module is null or p_module not in ('All','Organization Registry','Admin Assignments','Identity Verification') or p_days is null or p_days not in (0,7,30,90) or length(coalesce(p_query,''))>200 then raise exception 'Invalid audit filter' using errcode='22023'; end if;
 with events as (
 select h.id,h.created_at,'Organization Registry'::text as category,h.action,h.organization_name as subject,h.organization_id::text as reference,h.performed_by,case when h.action='Edited' then 'Changed fields: '||array_to_string(h.changed_fields,', ') else 'Organization record created' end as details,null::text as previous_value,null::text as new_value,null::text as affected_user from kaisa_monitoring_private.organization_record_audit h
 union all
 select h.id,h.created_at,'Organization Registry',case when h.new_status='published' and h.previous_status='unpublished' then 'Republished' when h.new_status='published' then 'Published' when h.new_status='unpublished' then 'Unpublished' when h.new_status='archived' then 'Archived' else 'Status changed' end,coalesce(o.name,h.organization_id::text),h.organization_id::text,h.performed_by,h.reason,h.previous_status,h.new_status,null::text from kaisa_monitoring_private.organization_status_history h left join public.kaisa_organizations o on o.id=h.organization_id
 union all
 select h.id,h.created_at,'Admin Assignments',h.action,coalesce(o.name,h.organization_id::text),h.organization_id::text,h.performed_by,concat_ws(' | ',h.reason,case when nullif(h.authorization_reference,'') is not null then 'Authorization reference: '||h.authorization_reference end),h.previous_role,h.new_role,coalesce(r.full_name,h.user_id::text) from kaisa_monitoring_private.admin_assignment_history h left join public.kaisa_organizations o on o.id=h.organization_id left join public.resident_profiles r on r.user_id=h.user_id
 union all
 select r.id,r.reviewed_at,'Identity Verification',
 case when r.status='approved' then 'Approved' else 'Disapproved' end,
 'Identity verification request',r.id::text,r.reviewed_by,'Verification decision recorded',
 'pending',r.status,null::text
 from public.kaisa_identity_requests r
 where r.reviewed_at is not null and r.status in ('approved','rejected')
 ), labeled as (
 select e.*,coalesce(u.email,e.performed_by::text,'Unknown actor') as actor from events e left join auth.users u on u.id=e.performed_by
 ), filtered as (
 select * from labeled where (p_module='All' or category=p_module) and (p_days=0 or created_at>=now()-make_interval(days=>p_days)) and (coalesce(p_query,'')='' or strpos(lower(concat_ws(' ',action,subject,reference,details,actor,affected_user,performed_by::text)),lower(p_query))>0)
 ), page as (select * from filtered order by created_at desc,category,id desc limit 50 offset p_offset)
 select jsonb_build_object('total',(select count(*) from filtered),'registry',(select count(*) from filtered where category='Organization Registry'),'assignments',(select count(*) from filtered where category='Admin Assignments'),'identity',(select count(*) from filtered where category='Identity Verification'),'rows',coalesce((select jsonb_agg(to_jsonb(page) order by created_at desc,category,id desc) from page),'[]'::jsonb)) into result;
 return result;
end; $function$;

notify pgrst, 'reload schema';
commit;
