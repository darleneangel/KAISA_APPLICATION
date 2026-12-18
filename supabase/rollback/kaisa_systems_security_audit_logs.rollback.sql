begin;

-- Rollback for 20261219050000_kaisa_systems_security_audit_logs.sql.
-- Restores the 5-parameter kaisa_systems_security_logs RPC without affecting
-- pre-existing audit tables.

drop function if exists public.kaisa_systems_security_logs(integer, text, text, integer, integer, text);
drop function if exists kaisa_systems_private.security_logs(integer, text, text, integer, integer, text);
drop function if exists public.kaisa_systems_log_audit_event(text, text, text, text, text);
drop function if exists kaisa_systems_private.log_systems_audit_event(text, text, text, text, text, text, text, uuid);
drop table if exists kaisa_systems_private.systems_audit_events;

notify pgrst, 'reload schema';

commit;
