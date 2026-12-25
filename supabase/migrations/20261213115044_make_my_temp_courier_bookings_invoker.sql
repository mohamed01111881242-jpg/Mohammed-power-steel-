
alter function public.list_my_temp_courier_bookings() security invoker;
alter function public.list_my_temp_courier_bookings() set search_path = '';
revoke all on function public.list_my_temp_courier_bookings() from public, anon;
grant execute on function public.list_my_temp_courier_bookings() to authenticated;
