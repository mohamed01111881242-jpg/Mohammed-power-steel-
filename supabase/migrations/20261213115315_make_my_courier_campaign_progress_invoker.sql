-- Restrict incentive campaign visibility to members of its organization.
-- The courier progress RPC now runs under caller privileges and the campaign RLS policy.
drop policy if exists courier_incentive_campaigns_select_org_members on public.courier_incentive_campaigns;
create policy courier_incentive_campaigns_select_org_members
on public.courier_incentive_campaigns
for select to authenticated
using (private.is_org_member(organization_id));

grant select (id, organization_id, name, description, starts_at, ends_at, target_completed_deliveries, reward_egp, is_active)
on public.courier_incentive_campaigns to authenticated;

alter function public.get_my_courier_campaign_progress(uuid) security invoker;
alter function public.get_my_courier_campaign_progress(uuid) set search_path = '';
revoke all on function public.get_my_courier_campaign_progress(uuid) from public, anon;
grant execute on function public.get_my_courier_campaign_progress(uuid) to authenticated;
