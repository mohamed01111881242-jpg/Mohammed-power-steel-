
-- Keep the privileged finance implementation outside the exposed API schema.
ALTER FUNCTION public.admin_get_finance_overview() SET SCHEMA private;

REVOKE ALL ON FUNCTION private.admin_get_finance_overview() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.admin_get_finance_overview() TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_get_finance_overview()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.admin_get_finance_overview();
$function$;

REVOKE ALL ON FUNCTION public.admin_get_finance_overview() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_get_finance_overview() TO authenticated;
