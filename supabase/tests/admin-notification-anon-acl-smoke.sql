-- Disposable ACL smoke test for the proposed admin notification hardening.
\set ON_ERROR_STOP on
BEGIN;

DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END
$roles$;

CREATE FUNCTION public.admin_list_notification_batches() RETURNS integer LANGUAGE sql AS $stub$ SELECT 1 $stub$;
CREATE FUNCTION public.admin_search_notification_recipients(text) RETURNS integer LANGUAGE sql AS $stub$ SELECT 1 $stub$;
CREATE FUNCTION public.admin_send_platform_notification(text,uuid,text,text,text,text,text[]) RETURNS integer LANGUAGE sql AS $stub$ SELECT 1 $stub$;
CREATE FUNCTION public.commercial_public_tenant_storefront(text,text) RETURNS integer LANGUAGE sql AS $stub$ SELECT 1 $stub$;

-- Match Supabase explicit per-role function ACLs; local PostgreSQL defaults to PUBLIC EXECUTE.
REVOKE ALL ON FUNCTION public.admin_list_notification_batches() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_search_notification_recipients(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_send_platform_notification(text,uuid,text,text,text,text,text[]) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.commercial_public_tenant_storefront(text,text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.admin_list_notification_batches() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_search_notification_recipients(text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_send_platform_notification(text,uuid,text,text,text,text,text[]) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.commercial_public_tenant_storefront(text,text) TO anon, authenticated;

\ir ../proposed/20261223_admin_notification_anon_execute_hardening.sql

DO $assert$
BEGIN
  IF has_function_privilege('anon','public.admin_list_notification_batches()','EXECUTE')
     OR has_function_privilege('anon','public.admin_search_notification_recipients(text)','EXECUTE')
     OR has_function_privilege('anon','public.admin_send_platform_notification(text,uuid,text,text,text,text,text[])','EXECUTE') THEN
    RAISE EXCEPTION 'An administrative notification RPC remains executable by anon';
  END IF;
  IF NOT has_function_privilege('authenticated','public.admin_list_notification_batches()','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.admin_search_notification_recipients(text)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.admin_send_platform_notification(text,uuid,text,text,text,text,text[])','EXECUTE') THEN
    RAISE EXCEPTION 'Authenticated RPC access was not preserved';
  END IF;
  IF NOT has_function_privilege('anon','public.commercial_public_tenant_storefront(text,text)','EXECUTE') THEN
    RAISE EXCEPTION 'Public storefront anonymous access was unexpectedly revoked';
  END IF;
END
$assert$;

DROP FUNCTION public.admin_list_notification_batches();
DROP FUNCTION public.admin_search_notification_recipients(text);
DROP FUNCTION public.admin_send_platform_notification(text,uuid,text,text,text,text,text[]);
DROP FUNCTION public.commercial_public_tenant_storefront(text,text);

ROLLBACK;
