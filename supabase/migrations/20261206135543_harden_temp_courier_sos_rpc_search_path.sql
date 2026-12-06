-- All relations and helper calls in this SECURITY DEFINER RPC are schema-qualified.
-- Use an empty search_path to prevent object shadowing during SOS handling.
ALTER FUNCTION public.trigger_temp_courier_sos(uuid, double precision, double precision, text)
SET search_path = '';
