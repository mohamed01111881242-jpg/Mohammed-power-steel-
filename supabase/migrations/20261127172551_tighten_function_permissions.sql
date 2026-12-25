
alter function public.set_updated_at() set search_path = public;

revoke all on function public.is_org_member(uuid, uuid) from public, anon;
revoke all on function public.has_org_role(uuid, text[], uuid) from public, anon;
revoke all on function public.is_platform_admin() from public, anon;
revoke all on function public.start_organization_trial(uuid, text) from public, anon;
revoke all on function public.get_organization_subscription_access(uuid) from public, anon;
revoke all on function public.get_platform_subscription_dashboard() from public, anon;

grant execute on function public.is_org_member(uuid, uuid) to authenticated, service_role;
grant execute on function public.has_org_role(uuid, text[], uuid) to authenticated, service_role;
grant execute on function public.is_platform_admin() to authenticated, service_role;
grant execute on function public.start_organization_trial(uuid, text) to authenticated, service_role;
grant execute on function public.get_organization_subscription_access(uuid) to authenticated, service_role;
grant execute on function public.get_platform_subscription_dashboard() to authenticated, service_role;
