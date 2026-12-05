-- This function is invoked only by database triggers, never directly through PostgREST.
revoke all on function public.capture_admin_courier_location_history() from public,anon,authenticated;
