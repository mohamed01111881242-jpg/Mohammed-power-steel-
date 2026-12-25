-- PROPOSAL ONLY — DO NOT APPLY TO PRODUCTION.
-- Owner workspace read access for draft and inactive booking configuration.
-- Public policies remain unchanged; this adds an authenticated organization-scoped path.

drop policy if exists booking_providers_owner_read on public.booking_providers;
create policy booking_providers_owner_read on public.booking_providers
for select to authenticated
using (private.has_org_role(organization_id,array['owner','admin','manager']));

drop policy if exists booking_resources_owner_read on public.booking_resources;
create policy booking_resources_owner_read on public.booking_resources
for select to authenticated
using (exists (
  select 1
  from public.booking_providers p
  where p.id=provider_id
    and private.has_org_role(p.organization_id,array['owner','admin','manager'])
));

drop policy if exists booking_hours_owner_read on public.booking_resource_hours;
create policy booking_hours_owner_read on public.booking_resource_hours
for select to authenticated
using (exists (
  select 1
  from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  where r.id=resource_id
    and private.has_org_role(p.organization_id,array['owner','admin','manager'])
));

drop policy if exists booking_exceptions_owner_read on public.booking_resource_exceptions;
create policy booking_exceptions_owner_read on public.booking_resource_exceptions
for select to authenticated
using (exists (
  select 1
  from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  where r.id=resource_id
    and private.has_org_role(p.organization_id,array['owner','admin','manager'])
));

drop policy if exists booking_prices_owner_read on public.booking_price_rules;
create policy booking_prices_owner_read on public.booking_price_rules
for select to authenticated
using (exists (
  select 1
  from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  where r.id=resource_id
    and private.has_org_role(p.organization_id,array['owner','admin','manager'])
));
