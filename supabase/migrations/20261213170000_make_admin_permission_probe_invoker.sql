-- The public permission probe is a thin API wrapper only.
-- Keep the actual privileged lookup in the private SECURITY DEFINER helper.
ALTER FUNCTION public.admin_check_platform_permission(text) SECURITY INVOKER;
CREATE OR REPLACE FUNCTION public.admin_check_platform_permission(p_permission text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT coalesce(private.has_platform_permission(p_permission), false);
$function$;
REVOKE ALL ON FUNCTION public.admin_check_platform_permission(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_check_platform_permission(text) TO authenticated;
