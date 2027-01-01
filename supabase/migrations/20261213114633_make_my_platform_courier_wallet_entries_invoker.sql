
drop policy if exists platform_courier_wallet_self_read on public.platform_courier_wallet_ledger;
create policy platform_courier_wallet_self_read
on public.platform_courier_wallet_ledger
for select to authenticated
using (courier_user_id = (select auth.uid()));

revoke all on table public.platform_courier_wallet_ledger from anon, authenticated;
grant select (id, courier_user_id, delivery_request_id, entry_type, amount_egp, status, description, created_at)
on public.platform_courier_wallet_ledger to authenticated;

alter function public.list_my_platform_courier_wallet_entries()
security invoker;
alter function public.list_my_platform_courier_wallet_entries()
set search_path = '';
