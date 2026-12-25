
drop policy if exists platform_courier_payouts_self_read on public.platform_courier_payout_requests;
create policy platform_courier_payouts_self_read
on public.platform_courier_payout_requests
for select to authenticated
using (courier_user_id = (select auth.uid()));

revoke all on table public.platform_courier_payout_requests from anon, authenticated;
grant select (id, courier_user_id, amount_egp, note, status, review_note, created_at, paid_at)
on public.platform_courier_payout_requests to authenticated;

alter function public.list_my_platform_courier_payouts()
security invoker;
alter function public.list_my_platform_courier_payouts()
set search_path = '';
