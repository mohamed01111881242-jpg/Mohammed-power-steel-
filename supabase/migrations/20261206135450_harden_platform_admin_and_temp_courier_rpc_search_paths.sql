-- These SECURITY DEFINER functions qualify all relation and auth references.
-- Pin an empty search_path to prevent object shadowing during execution.
ALTER FUNCTION public.admin_check_platform_permission(text)
SET search_path = '';

ALTER FUNCTION public.admin_list_temp_courier_bookings()
SET search_path = '';

ALTER FUNCTION public.list_my_temp_courier_bookings()
SET search_path = '';
