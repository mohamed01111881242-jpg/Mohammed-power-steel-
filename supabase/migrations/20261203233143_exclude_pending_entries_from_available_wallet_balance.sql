
create or replace function public.get_my_platform_courier_wallet_summary()
returns jsonb language plpgsql stable security definer set search_path=''
as $fn$
declare v_user uuid:=(select auth.uid());v_credit numeric(12,2);v_debit numeric(12,2);v_pending numeric(12,2);v_reserved numeric(12,2);
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select coalesce(sum(case when entry_type in ('earning','bonus','adjustment') and status in ('approved','paid') then amount_egp else 0 end),0),
  coalesce(sum(case when entry_type='deduction' and status in ('approved','paid') then amount_egp else 0 end),0),
  coalesce(sum(case when status='pending' then amount_egp else 0 end),0)
 into v_credit,v_debit,v_pending
 from public.platform_courier_wallet_ledger where courier_user_id=v_user;
 select coalesce(sum(amount_egp),0) into v_reserved from public.platform_courier_payout_requests
 where courier_user_id=v_user and status in ('pending','approved','paid');
 return jsonb_build_object('posted_credit',v_credit,'posted_debit',v_debit,'pending_entries',v_pending,
  'reserved_payouts',v_reserved,'available_balance',greatest(0,v_credit-v_debit-v_reserved));
end;
$fn$;
revoke all on function public.get_my_platform_courier_wallet_summary() from public,anon;
grant execute on function public.get_my_platform_courier_wallet_summary() to authenticated;
