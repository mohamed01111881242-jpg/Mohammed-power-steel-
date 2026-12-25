
-- Make the listed delivery-company directory obey caller RLS instead of bypassing it.
ALTER FUNCTION public.list_delivery_company_directory() SECURITY INVOKER;

-- These admin routines already qualify all table/helper references and authenticate
-- the platform administrator internally. Remove mutable schemas from their path.
ALTER FUNCTION public.admin_list_temp_courier_incidents() SET search_path = '';
ALTER FUNCTION public.admin_resolve_temp_courier_incident(uuid,text,text) SET search_path = '';
