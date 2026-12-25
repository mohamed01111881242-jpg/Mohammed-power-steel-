
-- Move privileged courier administration read endpoints into the private schema.
ALTER FUNCTION public.admin_list_all_couriers() SET SCHEMA private;
REVOKE ALL ON FUNCTION private.admin_list_all_couriers() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.admin_list_all_couriers() TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_list_all_couriers()
RETURNS TABLE(
 user_id uuid,email text,display_name text,phone text,courier_type text,
 organization_id uuid,organization_name text,company_status text,approval_status text,
 is_available boolean,current_city text,last_seen_at timestamptz,active_tasks bigint,created_at timestamptz
)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $function$ SELECT * FROM private.admin_list_all_couriers(); $function$;
REVOKE ALL ON FUNCTION public.admin_list_all_couriers() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_all_couriers() TO authenticated;

ALTER FUNCTION public.admin_list_courier_live_map_points() SET SCHEMA private;
REVOKE ALL ON FUNCTION private.admin_list_courier_live_map_points() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.admin_list_courier_live_map_points() TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_list_courier_live_map_points()
RETURNS TABLE(
 user_id uuid,email text,display_name text,courier_type text,organization_id uuid,
 organization_name text,latitude double precision,longitude double precision,
 is_available boolean,current_city text,last_seen_at timestamptz,active_tasks bigint
)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $function$ SELECT * FROM private.admin_list_courier_live_map_points(); $function$;
REVOKE ALL ON FUNCTION public.admin_list_courier_live_map_points() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_courier_live_map_points() TO authenticated;

ALTER FUNCTION public.admin_list_courier_reliability_alerts() SET SCHEMA private;
REVOKE ALL ON FUNCTION private.admin_list_courier_reliability_alerts() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.admin_list_courier_reliability_alerts() TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_list_courier_reliability_alerts()
RETURNS TABLE(
 user_id uuid,courier_type text,organization_id uuid,display_name text,
 rejected_count bigint,late_count bigint,no_response_count bigint,total_events bigint
)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $function$ SELECT * FROM private.admin_list_courier_reliability_alerts(); $function$;
REVOKE ALL ON FUNCTION public.admin_list_courier_reliability_alerts() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_courier_reliability_alerts() TO authenticated;
