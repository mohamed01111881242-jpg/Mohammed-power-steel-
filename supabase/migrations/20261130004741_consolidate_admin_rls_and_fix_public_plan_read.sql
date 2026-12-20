-- Merge platform-owner visibility into existing authenticated policies instead of
-- adding parallel policies, and keep anon policies free of private helper calls.
drop policy if exists "platform_admin_select_all_profiles" on public.profiles;
drop policy if exists "platform_admin_select_all_requests" on public.service_requests;
drop policy if exists "platform_admin_select_all_offers" on public.offers;
drop policy if exists "platform_admin_select_all_activity" on public.activity_log;

-- provider_reviews is not part of every supported baseline. Only touch it when present.
do $$
begin
  if to_regclass('public.provider_reviews') is not null then
    execute 'drop policy if exists "platform_admin_select_all_reviews" on public.provider_reviews';
    execute 'drop policy if exists "provider_reviews_admin_select_pending" on public.provider_reviews';
    execute 'create policy "provider_reviews_admin_select_pending" on public.provider_reviews for select to authenticated using (private.is_platform_admin())';
  end if;
end;
$$;

drop policy if exists "profile_select_self" on public.profiles;
create policy "profile_select_self" on public.profiles
for select to authenticated
using (id = (select auth.uid()) or private.is_platform_admin());

drop policy if exists "activity_select_members" on public.activity_log;
create policy "activity_select_members" on public.activity_log
for select to authenticated
using (
  (organization_id is not null and private.is_org_member(organization_id))
  or private.is_platform_admin()
);

drop policy if exists "offer_select_parties" on public.offers;
create policy "offer_select_parties" on public.offers
for select to authenticated
using (
  private.is_platform_admin()
  or private.is_org_member(provider_organization_id)
  or exists (
    select 1 from public.service_requests r
    join public.memberships m on m.organization_id = r.organization_id
    where r.id = offers.request_id and m.user_id = (select auth.uid())
  )
);

drop policy if exists "request_select_members" on public.service_requests;
create policy "request_select_members" on public.service_requests
for select to authenticated
using (private.is_org_member(organization_id) or private.is_platform_admin());

drop policy if exists "plans_read_active" on public.subscription_plans;
create policy "plans_read_active" on public.subscription_plans
for select to anon, authenticated
using (is_active = true);
