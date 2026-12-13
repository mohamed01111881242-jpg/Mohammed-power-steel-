-- Harden selected authenticated SECURITY DEFINER RPCs against search_path shadowing.
-- These functions use schema-qualified application relations and helpers; pg_catalog
-- remains implicitly available with an empty search_path.
ALTER FUNCTION public.apply_for_temp_courier_booking(uuid, numeric, text) SET search_path = '';
ALTER FUNCTION public.bus_admin_record_driver_payment(uuid, numeric, text, text) SET search_path = '';
ALTER FUNCTION public.bus_admin_set_driver_rewards_config(integer, integer, integer) SET search_path = '';
ALTER FUNCTION public.bus_admin_set_wallet_commission(numeric) SET search_path = '';
ALTER FUNCTION public.bus_admin_wallet_overview() SET search_path = '';
ALTER FUNCTION public.bus_driver_wallet_summary() SET search_path = '';
ALTER FUNCTION public.cancel_temp_courier_booking(uuid, text) SET search_path = '';
ALTER FUNCTION public.confirm_temp_courier_attendance(uuid, text) SET search_path = '';
ALTER FUNCTION public.confirm_temp_courier_booking(uuid) SET search_path = '';
ALTER FUNCTION public.create_temp_courier_booking(uuid, text, text, text, text, text, timestamptz, timestamptz, integer, numeric, text, numeric, text, text, text, text) SET search_path = '';
ALTER FUNCTION public.get_temp_courier_live_location(uuid) SET search_path = '';
