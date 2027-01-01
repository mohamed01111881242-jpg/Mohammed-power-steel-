
REVOKE EXECUTE ON FUNCTION public.admin_dispatch_next_platform_courier(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_get_finance_overview() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_get_platform_operations_report() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_get_platform_subscription_dashboard() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_list_delivery_operations() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_list_finance_wallet_recipients() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.bus_admin_set_route_direction(uuid, text, text, uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.admin_dispatch_next_platform_courier(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_get_finance_overview() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_get_platform_operations_report() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_get_platform_subscription_dashboard() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_list_delivery_operations() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_list_finance_wallet_recipients() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.bus_admin_set_route_direction(uuid, text, text, uuid) TO authenticated, service_role;
