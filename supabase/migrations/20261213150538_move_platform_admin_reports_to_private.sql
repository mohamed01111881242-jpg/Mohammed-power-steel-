
-- Keep platform reporting and subscription dashboard implementations private.
ALTER FUNCTION public.admin_get_platform_operations_report() SET SCHEMA private;
REVOKE ALL ON FUNCTION private.admin_get_platform_operations_report() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.admin_get_platform_operations_report() TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_get_platform_operations_report()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.admin_get_platform_operations_report();
$function$;
REVOKE ALL ON FUNCTION public.admin_get_platform_operations_report() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_get_platform_operations_report() TO authenticated;

ALTER FUNCTION public.admin_get_platform_subscription_dashboard() SET SCHEMA private;
REVOKE ALL ON FUNCTION private.admin_get_platform_subscription_dashboard() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.admin_get_platform_subscription_dashboard() TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_get_platform_subscription_dashboard()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.admin_get_platform_subscription_dashboard();
$function$;
REVOKE ALL ON FUNCTION public.admin_get_platform_subscription_dashboard() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_get_platform_subscription_dashboard() TO authenticated;
