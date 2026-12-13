-- Expose opening status through caller RLS instead of SECURITY DEFINER bypass.
ALTER FUNCTION public.is_organization_open_now(uuid) SECURITY INVOKER;
ALTER FUNCTION public.is_restaurant_open_now(uuid) SECURITY INVOKER;
