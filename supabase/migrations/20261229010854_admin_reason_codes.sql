begin;

-- Existing decisions have no recorded code. Leave those values null.
alter table kaisa_monitoring_private.event_decisions
  add column reason_code text check (reason_code in
    ('R01','R02','R03','R04','R05','R06','R07','R08','R09','R10'));

CREATE OR REPLACE FUNCTION public.kaisa_event_decision(p_event uuid, p_action text, p_code text DEFAULT NULL::text, p_other text DEFAULT NULL::text, p_deadline date DEFAULT NULL::date, p_organization uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e public.kaisa_events%rowtype;
  reason text;
  correction text;
  decision_id bigint;
  warning jsonb;
begin
  if p_action in ('acknowledge','request_review') then
    if public.kaisa_admin_is_allowed(p_organization) is not true or not exists (
      select from public.kaisa_event_checkin_sessions
      where event_id=p_event and organization_id=p_organization
    ) then raise exception 'KAISA_ORG_ADMIN_NOT_AUTHORIZED'; end if;
  else
    perform kaisa_monitoring_private.require_operations_moderation();
  end if;
  select * into strict e from public.kaisa_events where id=p_event for update;
  if e.status='on_hold' then
    warning := kaisa_monitoring_private.event_warning(p_event);
  end if;
  if p_action in ('acknowledge','request_review') then
    if e.status<>'on_hold' or warning is null
      or (p_action='acknowledge' and (warning->>'acknowledged')::boolean)
      or (p_action='request_review' and (warning->>'requested')::boolean)
    then raise exception 'KAISA_INVALID_EVENT_TRANSITION'; end if;
    perform kaisa_monitoring_private.write_org_audit(p_organization,auth.uid(),
      case when p_action='acknowledge' then 'Warning acknowledged' else 'Review requested' end,
      'Events',e.title);
  else
    if not coalesce((p_action='hold' and e.status='published' and e.ends_at>now())
      or (p_action='release' and e.status='on_hold' and e.ends_at>now())
      or (p_action='cancel' and e.status='on_hold'),false)
    then raise exception 'KAISA_INVALID_EVENT_TRANSITION'; end if;
    if p_action='hold' and (p_deadline is not null and p_deadline < (now() at time zone 'Asia/Manila')::date)
    then raise exception 'KAISA_INVALID_DEADLINE'; end if;
    if p_code='R10' then
      reason := nullif(btrim(p_other, E' \t\r\n'),'');
    elsif p_action='release' then
      reason := case p_code when 'R01' then 'Requirements complete'
        when 'R09' then 'Corrective action completed' end;
    else
      reason := case p_code when 'R02' then 'Incomplete requirements'
        when 'R03' then 'Invalid or inconsistent information'
        when 'R05' then 'Policy non-compliance'
        when 'R06' then 'Unable to verify submitted information'
        when 'R07' then 'Unauthorized activity'
        when 'R08' then 'Requested by authorized party' end;
    end if;
    if reason is null or length(reason)>500 then raise exception 'KAISA_INVALID_REASON'; end if;
    if p_action='hold' then
      correction := case p_code
        when 'R02' then 'Complete the missing requirements.'
        when 'R03' then 'Correct the inconsistent event information.'
        when 'R05' then 'Revise the event to comply with policy.'
        when 'R06' then 'Provide verifiable event information.'
        when 'R07' then 'Obtain authorization or remove the activity.'
        else 'Resolve the stated concern with Operations.' end;
    end if;
    -- Keep the original schedule intact. Publication triggers run on release only.
    update public.kaisa_events set
      status=case p_action when 'hold' then 'on_hold' when 'release' then 'published' else 'cancelled' end,
      cancellation_reason=case when p_action='cancel' then reason end
    where id=p_event;
    update public.kaisa_event_checkin_sessions
    set active=(p_action='release' and e.attendance_tracking)
    where event_id=p_event;
  end if;
  insert into kaisa_monitoring_private.event_decisions(event_id,actor_id,action,reason,deadline,corrective_action,reason_code)
  values(p_event,auth.uid(),p_action,reason,case when p_action='hold' then p_deadline end,correction,
    case when p_action in ('hold','release','cancel') then p_code end)
  returning id into decision_id;
  if p_action in ('hold','release','cancel') then
    insert into public.kaisa_notifications(recipient_id,kind,title,body,target_path,dedupe_key)
    select r.user_id,'event',case p_action when 'hold' then 'Event on hold'
      when 'release' then 'Event hold released' else 'Event cancelled' end,
      left(e.title,500),'/resident/my-events','event-decision:'||decision_id||':'||r.user_id
    from public.kaisa_event_registrations r
    where r.event_id=p_event and r.status='registered';
  end if;
end $function$;

notify pgrst, 'reload schema';
commit;
