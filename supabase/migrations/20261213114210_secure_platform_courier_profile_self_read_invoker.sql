-- Expose only a courier's own non-location profile fields and safe presence summary.
-- Keep coordinates and administrative review fields unavailable to authenticated clients.
drop policy if exists platform_courier_profile_self_read on public.platform_courier_profiles;
create policy platform_courier_profile_self_read
on public.platform_courier_profiles
for select to authenticated
using (user_id = (select auth.uid()));

drop policy if exists platform_courier_presence_self_read on public.platform_courier_presence;
create policy platform_courier_presence_self_read
on public.platform_courier_presence
for select to authenticated
using (user_id = (select auth.uid()));

revoke all on table public.platform_courier_profiles from anon, authenticated;
revoke all on table public.platform_courier_presence from anon, authenticated;

grant select (user_id, display_name, phone, vehicle_type, service_areas, approval_status)
on public.platform_courier_profiles to authenticated;

grant select (user_id, is_available, current_city, last_seen_at, location_permission)
on public.platform_courier_presence to authenticated;

alter function public.get_my_platform_courier_profile()
security invoker;
alter function public.get_my_platform_courier_profile()
set search_path = '';
