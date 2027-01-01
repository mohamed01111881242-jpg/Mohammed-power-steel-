
drop policy if exists marketplace_promotions_platform_moderate on public.marketplace_promotions;
create policy marketplace_promotions_platform_moderate
on public.marketplace_promotions for update to authenticated
using (private.is_platform_admin())
with check (private.is_platform_admin() and status in ('active','rejected','paused'));
