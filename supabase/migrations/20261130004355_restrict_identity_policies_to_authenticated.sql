
-- Keep identity- and membership-scoped policies off the anon role.
drop policy if exists "activity_insert_members" on public.activity_log;
create policy "activity_insert_members" on public.activity_log
for insert to authenticated
with check (
  actor_user_id = (select auth.uid())
  and organization_id is not null
  and private.is_org_member(organization_id)
);
drop policy if exists "activity_select_members" on public.activity_log;
create policy "activity_select_members" on public.activity_log
for select to authenticated
using (organization_id is not null and private.is_org_member(organization_id));

drop policy if exists "membership_insert_owner" on public.memberships;
create policy "membership_insert_owner" on public.memberships
for insert to authenticated
with check (
  user_id = (select auth.uid())
  and exists (
    select 1 from public.organizations o
    where o.id = memberships.organization_id
      and o.created_by = (select auth.uid())
  )
);
drop policy if exists "membership_select_team" on public.memberships;
create policy "membership_select_team" on public.memberships
for select to authenticated
using (
  user_id = (select auth.uid())
  or private.has_org_role(organization_id, array['owner','admin'])
);
drop policy if exists "membership_update_admins" on public.memberships;
create policy "membership_update_admins" on public.memberships
for update to authenticated
using (private.has_org_role(organization_id, array['owner','admin']))
with check (private.has_org_role(organization_id, array['owner','admin']));

drop policy if exists "offer_insert_provider_member" on public.offers;
create policy "offer_insert_provider_member" on public.offers
for insert to authenticated
with check (
  created_by = (select auth.uid())
  and private.is_org_member(provider_organization_id)
  and exists (
    select 1 from public.service_requests r
    where r.id = offers.request_id
      and r.status = 'open'
      and r.organization_id <> offers.provider_organization_id
  )
);
drop policy if exists "offer_select_parties" on public.offers;
create policy "offer_select_parties" on public.offers
for select to authenticated
using (
  private.is_org_member(provider_organization_id)
  or exists (
    select 1 from public.service_requests r
    join public.memberships m on m.organization_id = r.organization_id
    where r.id = offers.request_id and m.user_id = (select auth.uid())
  )
);
drop policy if exists "offer_update_parties" on public.offers;
create policy "offer_update_parties" on public.offers
for update to authenticated
using (
  private.has_org_role(provider_organization_id, array['owner','admin','manager'])
  or exists (
    select 1 from public.service_requests r
    join public.memberships m on m.organization_id = r.organization_id
    where r.id = offers.request_id
      and m.user_id = (select auth.uid())
      and m.member_role = any(array['owner','admin','manager'])
  )
)
with check (
  private.has_org_role(provider_organization_id, array['owner','admin','manager'])
  or exists (
    select 1 from public.service_requests r
    join public.memberships m on m.organization_id = r.organization_id
    where r.id = offers.request_id
      and m.user_id = (select auth.uid())
      and m.member_role = any(array['owner','admin','manager'])
  )
);

drop policy if exists "organization_insert_creator" on public.organizations;
create policy "organization_insert_creator" on public.organizations
for insert to authenticated
with check (created_by = (select auth.uid()));
drop policy if exists "organization_select_members" on public.organizations;
create policy "organization_select_members" on public.organizations
for select to authenticated
using (private.is_org_member(id) or private.is_platform_admin());
drop policy if exists "organization_update_admins" on public.organizations;
create policy "organization_update_admins" on public.organizations
for update to authenticated
using (private.has_org_role(id, array['owner','admin']))
with check (private.has_org_role(id, array['owner','admin']));

drop policy if exists "profile_insert_self" on public.profiles;
create policy "profile_insert_self" on public.profiles
for insert to authenticated
with check (id = (select auth.uid()));
drop policy if exists "profile_select_self" on public.profiles;
create policy "profile_select_self" on public.profiles
for select to authenticated
using (id = (select auth.uid()));
drop policy if exists "profile_update_self" on public.profiles;
create policy "profile_update_self" on public.profiles
for update to authenticated
using (id = (select auth.uid()))
with check (id = (select auth.uid()));

drop policy if exists "request_insert_member" on public.service_requests;
create policy "request_insert_member" on public.service_requests
for insert to authenticated
with check (
  created_by = (select auth.uid())
  and private.is_org_member(organization_id)
);
drop policy if exists "request_select_public_or_member" on public.service_requests;
create policy "request_select_public" on public.service_requests
for select to anon, authenticated
using (is_public = true and status = 'open');
create policy "request_select_members" on public.service_requests
for select to authenticated
using (private.is_org_member(organization_id));
drop policy if exists "request_update_member_admin" on public.service_requests;
create policy "request_update_member_admin" on public.service_requests
for update to authenticated
using (private.has_org_role(organization_id, array['owner','admin','manager']))
with check (private.has_org_role(organization_id, array['owner','admin','manager']));
