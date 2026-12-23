grant select on table public.delivery_courier_presence to authenticated;
grant select on table public.delivery_courier_assignments to authenticated;

drop policy if exists delivery_courier_presence_participant_read on public.delivery_courier_presence;
create policy delivery_courier_presence_participant_read
on public.delivery_courier_presence
for select
to authenticated
using (
  user_id = (select auth.uid())
  or private.has_org_role(organization_id, array['owner','admin','manager'])
  or private.is_platform_admin()
);

drop policy if exists delivery_courier_assignments_participant_read on public.delivery_courier_assignments;
create policy delivery_courier_assignments_participant_read
on public.delivery_courier_assignments
for select
to authenticated
using (
  courier_user_id = (select auth.uid())
  or private.has_org_role(provider_organization_id, array['owner','admin','manager'])
  or private.is_platform_admin()
);