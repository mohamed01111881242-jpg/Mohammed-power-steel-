-- Preserve public listed-restaurant hours while allowing restaurant managers
-- to read their own unlisted restaurant schedule under RLS.
drop policy if exists restaurant_hours_manager_read on public.restaurant_operating_hours;
create policy restaurant_hours_manager_read
on public.restaurant_operating_hours
for select to authenticated
using (
  private.has_org_role(restaurant_organization_id, array['owner','admin','manager']::text[])
);

alter function public.get_restaurant_weekly_hours(uuid)
security invoker;
alter function public.get_restaurant_weekly_hours(uuid)
set search_path = '';
