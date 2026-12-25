
create policy "platform_delivery_assignments_admin_read"
on public.platform_delivery_assignments
for select
to authenticated
using (public.admin_check_platform_permission('delivery.read'));

create policy "delivery_fee_settlements_admin_read"
on public.delivery_fee_settlements
for select
to authenticated
using (public.admin_check_platform_permission('finance.read'));

create policy "maaref_notification_jobs_admin_read"
on public.maaref_notification_jobs
for select
to authenticated
using (public.admin_check_platform_permission('reports.read'));
