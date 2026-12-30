-- Restrict courier operating-hours reads to the authenticated courier's own rows.
drop policy if exists platform_courier_hours_self_read on public.platform_courier_operating_hours;
create policy platform_courier_hours_self_read
on public.platform_courier_operating_hours
for select to authenticated
using (user_id = (select auth.uid()));

revoke all on table public.platform_courier_operating_hours from anon, authenticated;
grant select (user_id, weekday, opens_at, closes_at, is_off, timezone)
on public.platform_courier_operating_hours to authenticated;

alter function public.list_my_platform_courier_hours()
security invoker;
alter function public.list_my_platform_courier_hours()
set search_path = '';
