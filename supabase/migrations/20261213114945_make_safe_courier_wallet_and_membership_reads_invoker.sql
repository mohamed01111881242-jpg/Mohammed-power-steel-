
alter function public.get_my_platform_courier_wallet_summary() security invoker;
alter function public.get_my_platform_courier_wallet_summary() set search_path = '';

alter function public.list_my_delivery_company_memberships() security invoker;
alter function public.list_my_delivery_company_memberships() set search_path = '';

revoke all on function public.get_my_platform_courier_wallet_summary() from public, anon;
grant execute on function public.get_my_platform_courier_wallet_summary() to authenticated;

revoke all on function public.list_my_delivery_company_memberships() from public, anon;
grant execute on function public.list_my_delivery_company_memberships() to authenticated;
