-- Preserve public listed-hours visibility while allowing organization managers
-- to read their own unlisted organization's schedule under RLS.
drop policy if exists organization_hours_manager_read on public.organization_operating_hours;
create policy organization_hours_manager_read
on public.organization_operating_hours
for select to authenticated
using (
  private.has_org_role(organization_id, array['owner','admin','manager']::text[])
);

alter function public.get_organization_weekly_hours(uuid)
security invoker;
alter function public.get_organization_weekly_hours(uuid)
set search_path = '';
