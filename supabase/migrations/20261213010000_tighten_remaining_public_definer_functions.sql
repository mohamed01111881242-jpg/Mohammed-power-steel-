-- Keep the delivery-company directory under caller RLS instead of bypassing it.
ALTER FUNCTION public.list_delivery_company_directory() SECURITY INVOKER;

-- Both admin routines authenticate the platform administrator internally and
-- qualify their table/helper references, so an empty search_path is safe.
ALTER FUNCTION public.admin_list_temp_courier_incidents() SET search_path = '';
ALTER FUNCTION public.admin_resolve_temp_courier_incident(uuid,text,text) SET search_path = '';
