-- SECURITY DEFINER function uses fully qualified relations and auth.uid().
-- Pin an empty search_path to prevent object shadowing during execution.
ALTER FUNCTION public.list_available_temp_courier_bookings()
SET search_path = '';
