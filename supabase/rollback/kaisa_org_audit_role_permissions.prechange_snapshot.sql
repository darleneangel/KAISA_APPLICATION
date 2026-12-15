-- Read-only catalog snapshot taken before the proposed migration.
-- This file is documentary: all captured DDL below is intentionally commented
-- out and must not be executed.
--
-- Database facts:
--   public.kaisa_org_audit_events: RLS enabled, FORCE RLS disabled, 9 rows.
--   actor_user_id and actor_permissions did not exist.
--   The only SELECT policy was kaisa_org_audit_admin_read for authenticated.
--   The private writer and trigger function were executable only by postgres.
--   The feed and export RPCs were executable by authenticated and service_role.
--   The migration version 20261215070000 was not present in migration history.
--   authenticated had SELECT on the audit table; RLS scoped those rows.
--
-- Exact deployed audit policy:
/*
CREATE POLICY kaisa_org_audit_admin_read
ON public.kaisa_org_audit_events
AS PERMISSIVE
FOR SELECT
TO authenticated
USING (
  (SELECT public.kaisa_is_tier2((SELECT auth.uid() AS uid)))
  AND public.kaisa_admin_is_allowed(organization_id)
);
*/
--
-- Captured function definitions for audit functions changed by the proposal
-- are preserved as executable rollback definitions in
-- kaisa_org_audit_role_permissions.rollback.sql.
--
-- Existing export RPC; intentionally unchanged by the proposed migration:
/*
CREATE OR REPLACE FUNCTION public.kaisa_org_record_audit_export(
  p_organization_id uuid
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
begin
  if not (
    public.kaisa_admin_is_allowed(p_organization_id)
    and public.kaisa_is_tier2((select auth.uid()))
  ) then
    raise exception 'Organization administrator access required'
      using errcode = '42501';
  end if;
  perform kaisa_monitoring_private.write_org_audit(
    p_organization_id,
    (select auth.uid()),
    'Exported',
    'Audit Logs',
    'Organization audit log CSV'
  );
end;
$function$;
*/
--
-- Authorization helper definitions captured from pg_get_functiondef:
/*
CREATE OR REPLACE FUNCTION public.kaisa_admin_is_allowed(
  p_organization_id uuid
) RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT auth.uid() IS NOT NULL AND EXISTS (
    SELECT 1
    FROM public.kaisa_organization_memberships m
    JOIN public.kaisa_organizations o ON o.id = m.organization_id
    WHERE m.organization_id = p_organization_id
      AND m.user_id = auth.uid()
      AND m.role = 'Admin'
      AND m.status = 'approved'
      AND o.status = 'published'
  );
$function$;

CREATE OR REPLACE FUNCTION public.kaisa_is_tier2(
  p_uid uuid DEFAULT auth.uid()
) RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.kaisa_entitlements
    WHERE user_id = p_uid
      AND tier = 2
  );
$function$;

CREATE OR REPLACE FUNCTION public.kaisa_org_has_permission(
  p_organization_id uuid,
  p_permission_key text
) RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT auth.uid() IS NOT NULL AND (
    public.kaisa_admin_is_allowed(p_organization_id)
    OR (
      p_permission_key IN (
        'events.view',
        'attendance.scan',
        'reports.view',
        'reports.export',
        'organization.edit_profile'
      )
      AND EXISTS (
        SELECT 1
        FROM public.kaisa_organization_memberships m
        JOIN public.kaisa_org_staff_permission_grants g
          ON g.organization_id = m.organization_id
         AND g.user_id = m.user_id
        WHERE m.organization_id = p_organization_id
          AND m.user_id = auth.uid()
          AND m.status = 'approved'
          AND m.role = 'Officer'
          AND g.permission_key = p_permission_key
      )
    )
  );
$function$;

CREATE OR REPLACE FUNCTION public.kaisa_org_staff_access_context(
  p_organization_id uuid,
  p_required_permissions text[] DEFAULT '{}'::text[]
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  v_is_admin boolean;
  v_role text;
  v_permissions text[];
  v_allowed text[] := array[
    'events.view',
    'attendance.scan',
    'reports.view',
    'reports.export',
    'organization.edit_profile'
  ]::text[];
begin
  if auth.uid() is null then raise exception 'KAISA_LOGIN_REQUIRED'; end if;
  if exists (
    select 1
    from unnest(coalesce(p_required_permissions, array[]::text[]))
      requested(permission_key)
    where requested.permission_key is null
      or not (requested.permission_key = any(v_allowed))
  ) then
    raise exception 'KAISA_INVALID_PERMISSION';
  end if;

  v_is_admin := public.kaisa_admin_is_allowed(p_organization_id);
  select m.role
  into v_role
  from public.kaisa_organization_memberships m
  join public.kaisa_organizations o on o.id = m.organization_id
  where m.organization_id = p_organization_id
    and m.user_id = auth.uid()
    and m.status = 'approved'
    and o.status = 'published'
    and m.role in ('Admin', 'Officer');

  if v_role is null then raise exception 'KAISA_ORG_ADMIN_NOT_AUTHORIZED'; end if;

  select coalesce(
    array_agg(g.permission_key order by g.permission_key),
    array[]::text[]
  )
  into v_permissions
  from public.kaisa_org_staff_permission_grants g
  where g.organization_id = p_organization_id
    and g.user_id = auth.uid();

  return jsonb_build_object(
    'role', v_role,
    'is_admin', v_is_admin,
    'permissions',
      case when v_is_admin then to_jsonb(v_allowed) else to_jsonb(v_permissions) end,
    'can_access',
      v_is_admin or (
        v_role = 'Officer'
        and coalesce(v_permissions, array[]::text[])
          && coalesce(p_required_permissions, array[]::text[])
      )
  );
end;
$function$;
*/
--
-- Captured execution grants:
--   kaisa_monitoring_private.write_org_audit(...): postgres only.
--   public.kaisa_org_audit_feed(...): authenticated, service_role.
--   public.kaisa_org_record_audit_export(uuid): authenticated, service_role.
--   public.kaisa_admin_is_allowed(uuid): authenticated, service_role.
--   public.kaisa_is_tier2(uuid): anon, authenticated, service_role.
--   public.kaisa_org_has_permission(uuid,text): authenticated, service_role.
--   public.kaisa_org_staff_access_context(uuid,text[]): authenticated,
--   service_role.
--
-- Captured audit trigger definitions:
--   kaisa_org_audit_admin_assignment: AFTER INSERT on
--     kaisa_monitoring_private.admin_assignment_history ->
--     kaisa_monitoring_private.capture_org_audit().
--   kaisa_org_audit_attendance: AFTER INSERT on
--     public.kaisa_attendance_audit_logs ->
--     kaisa_monitoring_private.capture_org_audit().
--   kaisa_org_audit_event_created: AFTER INSERT on
--     public.kaisa_event_checkin_sessions ->
--     kaisa_monitoring_private.capture_org_audit().
--   kaisa_org_audit_event_deleted: BEFORE DELETE on public.kaisa_events ->
--     kaisa_monitoring_private.capture_org_audit().
--   kaisa_org_audit_event_edited: AFTER UPDATE on public.kaisa_events ->
--     kaisa_monitoring_private.capture_org_audit().
--   kaisa_org_audit_staff: AFTER INSERT on public.kaisa_org_staff_audit_logs ->
--     kaisa_monitoring_private.capture_org_audit().
--   kaisa_org_staff_invitation_audit: AFTER INSERT OR UPDATE on
--     public.kaisa_org_staff_invitations ->
--     public.kaisa_org_staff_invitation_audit().
--   kaisa_org_audit_membership: AFTER UPDATE on
--     public.kaisa_organization_memberships ->
--     kaisa_monitoring_private.capture_org_audit().
--   kaisa_org_audit_profile: AFTER UPDATE on
--     public.kaisa_organization_profiles ->
--     kaisa_monitoring_private.capture_org_audit().
--   kaisa_org_audit_profile_created: AFTER INSERT on
--     public.kaisa_organization_profiles ->
--     kaisa_monitoring_private.capture_org_audit().
--   kaisa_org_audit_certificates: AFTER INSERT on
--     public.kaisa_resident_certificates ->
--     kaisa_monitoring_private.capture_org_audit().
--   kaisa_community_org_record_audit: AFTER INSERT OR UPDATE on
--     public.kaisa_organizations ->
--     kaisa_monitoring_private.capture_community_org_record().
--
-- The proposal does not create, replace, or drop any trigger.
