-- PROPOSAL ONLY. Depends on platform-courier-cash-remittance-proposal.sql
-- and platform-courier-cash-remittance-rpcs-proposal.sql.
-- Courier-scoped read model: never exposes finance notes, company shares, or other couriers.
begin;

create or replace function public.get_my_platform_courier_remittance_dashboard()
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_user uuid := (select auth.uid());
  v_pending_cash bigint := 0;
  v_verified_cash bigint := 0;
  v_assessed bigint := 0;
  v_allocated bigint := 0;
  v_receipt_reversed bigint := 0;
  v_obligation_reversed bigint := 0;
  v_receipt_count bigint := 0;
  v_pending_count bigint := 0;
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;

  select
    coalesce(sum(case when verification_status='pending' then courier_cash_collected_piasters else 0 end),0),
    coalesce(sum(case when verification_status='verified' then courier_cash_collected_piasters else 0 end),0),
    count(*) filter (where verification_status='pending')
  into v_pending_cash,v_verified_cash,v_pending_count
  from public.platform_courier_collection_events
  where courier_user_id=v_user;

  select coalesce(sum(amount_piasters),0)
    into v_assessed
  from public.platform_courier_remittance_obligations
  where courier_user_id=v_user;

  select coalesce(sum(amount_piasters),0),count(distinct receipt_id)
    into v_allocated,v_receipt_count
  from public.platform_courier_remittance_allocations
  where courier_user_id=v_user;

  select coalesce(sum(r.amount_piasters),0)
    into v_receipt_reversed
  from public.platform_courier_remittance_reversals r
  join public.platform_courier_remittance_receipts p on p.id=r.receipt_id
  where p.courier_user_id=v_user;

  select coalesce(sum(amount_piasters),0)
    into v_obligation_reversed
  from public.platform_courier_remittance_reversals
  where receipt_id is null
    and obligation_id in (
      select id from public.platform_courier_remittance_obligations
      where courier_user_id=v_user
    );

  return jsonb_build_object(
    'pending_collection_egp',v_pending_cash::numeric/100,
    'verified_cash_collected_egp',v_verified_cash::numeric/100,
    'assessed_remittance_egp',v_assessed::numeric/100,
    'remitted_net_egp',(v_allocated-v_receipt_reversed)::numeric/100,
    'verified_remittance_due_egp',(v_assessed-v_allocated+v_receipt_reversed-v_obligation_reversed)::numeric/100,
    'receipts_count',v_receipt_count,
    'collections_pending_review',v_pending_count
  );
end
$function$;

revoke all on function public.get_my_platform_courier_remittance_dashboard() from public,anon;
grant execute on function public.get_my_platform_courier_remittance_dashboard() to authenticated;

commit;
