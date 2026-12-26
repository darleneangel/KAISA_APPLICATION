begin;
-- Preserve earlier free-text history. Apply only to new decisions.
create function kaisa_monitoring_private.validate_decision_reason(
  value text, allowed text[], remarks_required boolean
) returns text language plpgsql immutable set search_path='' as $$
declare
  code text := left(value,3);
  label text := case code
    when 'R01' then 'Requirements complete'
    when 'R02' then 'Incomplete requirements'
    when 'R03' then 'Invalid or inconsistent information'
    when 'R04' then 'Duplicate submission'
    when 'R05' then 'Policy non-compliance'
    when 'R06' then 'Unable to verify submitted information'
    when 'R07' then 'Unauthorized activity'
    when 'R08' then 'Requested by authorized party'
    when 'R09' then 'Corrective action completed'
    when 'R10' then 'Other reason' end;
  prefix text := code || ' — ' || label;
  notes text := btrim(substr(value,length(prefix)+3));
begin
  if code is null or label is null or (code <> 'R10' and not code = any(allowed))
    or (value <> prefix and left(value,length(prefix)+2) <> prefix || ': ')
    or ((remarks_required or code = 'R10') and length(notes) < 1) then
    raise exception 'Select a valid decision reason and provide required remarks.' using errcode='22023';
  end if;
  return code;
end $$;
revoke all on function kaisa_monitoring_private.validate_decision_reason(text,text[],boolean) from public,anon,authenticated;

create table kaisa_monitoring_private.membership_decisions(
  id uuid primary key default gen_random_uuid(),
  membership_id uuid not null, organization_id uuid not null, intake_id uuid,
  actor_id uuid not null, created_at timestamptz not null default clock_timestamp(),
  decision text not null, reason_code text not null, reason text not null,
  policy_reference text not null default 'Events, Organizations & Account Access'
);
alter table kaisa_monitoring_private.membership_decisions enable row level security;
revoke all on kaisa_monitoring_private.membership_decisions from public,anon,authenticated;
create function public.kaisa_org_admin_review_membership(
  p_membership_id uuid,p_organization_id uuid,p_decision text,p_intake_id uuid,p_reason text
) returns void language plpgsql security definer set search_path='' as $$
declare code text;
begin
  if auth.uid() is null or not coalesce(public.kaisa_admin_is_allowed(p_organization_id),false) then
    raise exception 'Unauthorized' using errcode='42501';
  end if;
  if length(p_reason)>500 then raise exception 'Reason too long' using errcode='22023'; end if;
  code := kaisa_monitoring_private.validate_decision_reason(p_reason,
    case when p_decision='approved' then array['R01'] else array['R02','R03','R04','R06'] end,false);
  perform public.kaisa_org_admin_review_membership(p_membership_id,p_organization_id,p_decision,p_intake_id);
  insert into kaisa_monitoring_private.membership_decisions
    (membership_id,organization_id,intake_id,actor_id,decision,reason_code,reason)
  values(p_membership_id,p_organization_id,p_intake_id,auth.uid(),p_decision,code,p_reason);
end $$;
revoke all on function public.kaisa_org_admin_review_membership(uuid,uuid,text),
  public.kaisa_org_admin_review_membership(uuid,uuid,text,uuid),
  public.kaisa_org_admin_review_membership(uuid,uuid,text,uuid,text) from public,anon,authenticated;
grant execute on function public.kaisa_org_admin_review_membership(uuid,uuid,text,uuid,text) to authenticated;

create function kaisa_systems_private.enforce_decision_reason() returns trigger
language plpgsql security definer set search_path='' as $$
declare options text[];
begin
  if tg_table_name='account_lifecycle' then
    options := case new.action when 'suspend' then array['R05','R07']
      when 'archive' then array['R08'] else array['R09'] end;
    perform kaisa_monitoring_private.validate_decision_reason(new.reason,options,new.action<>'suspend');
  elsif tg_table_name='security_incident_history' then
    if new.previous_status is null then return new; end if;
    options := case new.new_status when 'resolved' then array['R09']
      when 'dismissed' then array['R04','R06'] else array['R03','R07'] end;
    perform kaisa_monitoring_private.validate_decision_reason(new.reason,options,true);
  elsif tg_table_name='systems_audit_events' then
    if new.action='LGU Administrator Assignment' then
      options := case when new.new_status is null then array['R05','R08'] else array['R01','R08'] end;
      perform kaisa_monitoring_private.validate_decision_reason(new.reason,options,true);
    end if;
  end if;
  return new;
end $$;
revoke all on function kaisa_systems_private.enforce_decision_reason() from public,anon,authenticated;
create trigger account_reason before insert on kaisa_systems_private.account_lifecycle
for each row execute function kaisa_systems_private.enforce_decision_reason();
create trigger incident_reason before insert on kaisa_systems_private.security_incident_history
for each row execute function kaisa_systems_private.enforce_decision_reason();
create trigger assignment_reason before insert on kaisa_systems_private.systems_audit_events
for each row execute function kaisa_systems_private.enforce_decision_reason();
create function kaisa_systems_private.validate_incident_type() returns trigger
language plpgsql set search_path='' as $
begin
  if new.title is null or new.title not in ('Unauthorized Access Attempt','Suspicious Account Activity','Account Compromise',
    'Violation of Terms and Conditions','Misuse of Administrative Privileges','Data Privacy Incident',
    'System Malfunction','Other') then raise exception 'Invalid incident type' using errcode='22023'; end if;
  return new;
end $;
create trigger incident_type before insert or update of title on kaisa_systems_private.security_incidents
for each row execute function kaisa_systems_private.validate_incident_type();
create or replace function public.kaisa_community_decide_identity(
  p_request_id uuid,
  p_approve boolean,
  p_reason_code text default null,
  p_other text default null,
  p_remarks text default null
) returns void
language plpgsql security definer set search_path = ''
as $
declare
  v_reason text;
  v_target uuid;
  v_remarks text := nullif(btrim(p_remarks), '');
begin
  perform kaisa_monitoring_private.require_community_assignments();
  if p_approve is null or (p_approve and p_reason_code is distinct from 'R01') or length(coalesce(v_remarks,'')) > 400 then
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
  values(p_request_id, p_reason_code, v_remarks);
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
$;


-- New audit rows carry a section reference. Existing rows remain untouched.
alter table kaisa_systems_private.account_lifecycle add column policy_reference text;
alter table kaisa_systems_private.security_incident_history add column policy_reference text;
alter table kaisa_systems_private.systems_audit_events add column policy_reference text;
alter table kaisa_monitoring_private.organization_status_history add column policy_reference text;
alter table kaisa_monitoring_private.admin_assignment_history add column policy_reference text;
alter table kaisa_monitoring_private.identity_review_metadata add column policy_reference text;
alter table kaisa_monitoring_private.event_moderation_history add column policy_reference text;
create function kaisa_monitoring_private.policy_decision() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if tg_table_name='identity_review_metadata' then
    new.policy_reference := 'Account Registration & Eligibility';
  elsif tg_table_name='security_incident_history' then
    if new.previous_status is not null then
      new.policy_reference := 'Keeping Your Account Secure';
    end if;
  elsif tg_table_name='event_moderation_history' then
    perform kaisa_monitoring_private.validate_decision_reason(new.reason,
      case new.new_status when 'resolved' then array['R09']
        when 'dismissed' then array['R06'] else array['R05','R06'] end,true);
    new.policy_reference := 'Responsible Community Participation';
  elsif tg_table_name='organization_status_history' then
    perform kaisa_monitoring_private.validate_decision_reason(new.reason,
      case when new.new_status='published' then array['R01'] else array['R05','R08'] end,true);
    new.policy_reference := 'Events, Organizations & Account Access';
  elsif tg_table_name='admin_assignment_history' then
    perform kaisa_monitoring_private.validate_decision_reason(new.reason,
      case when new.new_role is null then array['R05','R08'] else array['R01','R08'] end,
      new.new_role is null);
    new.policy_reference := 'Events, Organizations & Account Access';
  elsif tg_table_name='account_lifecycle' then
    new.policy_reference := 'Events, Organizations & Account Access';
  elsif tg_table_name='systems_audit_events' then
    if new.action='LGU Administrator Assignment' then
      new.policy_reference := 'Events, Organizations & Account Access';
    end if;
  end if;
  return new;
end $$;
revoke all on function kaisa_monitoring_private.policy_decision() from public,anon,authenticated;
do $$
declare target regclass;
begin
  foreach target in array array[
    'kaisa_systems_private.account_lifecycle'::regclass,
    'kaisa_systems_private.security_incident_history'::regclass,
    'kaisa_systems_private.systems_audit_events'::regclass,
    'kaisa_monitoring_private.organization_status_history'::regclass,
    'kaisa_monitoring_private.admin_assignment_history'::regclass,
    'kaisa_monitoring_private.identity_review_metadata'::regclass,
    'kaisa_monitoring_private.event_moderation_history'::regclass
  ] loop
    execute format('create trigger record_decision_policy before insert on %s for each row execute function kaisa_monitoring_private.policy_decision()',target);
  end loop;
end $$;
commit;
