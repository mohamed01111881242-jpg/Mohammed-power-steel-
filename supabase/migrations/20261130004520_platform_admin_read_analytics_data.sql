-- Let verified platform owners read platform-wide records used by the admin dashboard.
-- These policies do not grant access to ordinary authenticated users.
create policy "platform_admin_select_all_profiles" on public.profiles
for select to authenticated
using (private.is_platform_admin());

create policy "platform_admin_select_all_requests" on public.service_requests
for select to authenticated
using (private.is_platform_admin());

create policy "platform_admin_select_all_offers" on public.offers
for select to authenticated
using (private.is_platform_admin());

create policy "platform_admin_select_all_activity" on public.activity_log
for select to authenticated
using (private.is_platform_admin());

-- Some schema baselines do not include provider_reviews. Add its policy only when present.
do $$
begin
  if to_regclass('public.provider_reviews') is not null then
    execute 'create policy "platform_admin_select_all_reviews" on public.provider_reviews for select to authenticated using (private.is_platform_admin())';
  end if;
end;
$$;
