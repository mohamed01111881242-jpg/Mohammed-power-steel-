
drop policy if exists marketplace_promotions_platform_read on public.marketplace_promotions;
create policy marketplace_promotions_platform_read
on public.marketplace_promotions for select to authenticated
using (private.is_platform_admin());
