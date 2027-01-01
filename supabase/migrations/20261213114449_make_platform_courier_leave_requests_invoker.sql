
drop policy if exists platform_courier_leave_self_read on public.platform_courier_leave_requests;
create policy platform_courier_leave_self_read
on public.platform_courier_leave_requests
for select to authenticated
using (courier_user_id = (select auth.uid()));

revoke all on table public.platform_courier_leave_requests from anon, authenticated;
grant select (id, courier_user_id, request_type, starts_at, ends_at, reason, status, review_reason, created_at)
on public.platform_courier_leave_requests to authenticated;

alter function public.list_my_platform_courier_leave_requests()
security invoker;
alter function public.list_my_platform_courier_leave_requests()
set search_path = '';
