-- Company couriers can read their own assignments. Related requests and
-- organizations are visible through membership-scoped RLS.
alter function public.list_my_delivery_tasks() security invoker;
alter function public.list_my_delivery_tasks() set search_path = '';
revoke all on function public.list_my_delivery_tasks() from public, anon;
grant execute on function public.list_my_delivery_tasks() to authenticated;
