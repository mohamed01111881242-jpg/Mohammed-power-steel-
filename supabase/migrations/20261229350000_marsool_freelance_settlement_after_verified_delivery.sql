-- Freelance Marsool settlement preview and payable accrual after verified delivery.
-- This records obligations/revenue only; it never claims cash collection or payout.
create or replace function public.marsool_support_preview_freelance_settlement(
 p_request_id uuid
) returns jsonb
language plpgsql security definer set search_path=''
as $function$
declare
 v_request public.marsool_delivery_requests%rowtype;
 v_assignment public.marsool_dispatch_assignments%rowtype;
 v_verification private.marsool_delivery_verification%rowtype;
 v_courier_entry public.marsool_finance_ledger%rowtype;
 v_commission_entry public.marsool_finance_ledger%rowtype;
 v_courier_key text;
 v_commission_key text;
 v_verified_event boolean;
begin
 if (select auth.uid()) is null
  or not public.admin_check_platform_permission('support.manage') then
  raise exception 'Marsool support management permission required' using errcode='42501';
 end if;
 if p_request_id is null then raise exception 'Request id is required'; end if;
 select * into v_request from public.marsool_delivery_requests
 where id=p_request_id for share;
 if not found then raise exception 'Marsool request not found'; end if;
 if v_request.request_status<>'delivered' then
  raise exception 'Request must be delivered before settlement review';
 end if;
 select * into v_assignment from public.marsool_dispatch_assignments
 where request_id=p_request_id and courier_kind='freelance'
  and assignment_status='completed' order by responded_at desc limit 1 for share;
 if not found then raise exception 'Completed freelance assignment is required'; end if;
 select * into v_verification from private.marsool_delivery_verification
 where request_id=p_request_id for share;
 if not found or v_verification.consumed_at is null then
  raise exception 'Customer delivery code must be verified before settlement review';
 end if;
 select exists(select 1 from public.marsool_dispatch_events
  where request_id=p_request_id and assignment_id=v_assignment.id
   and event_type='freelance_delivery_code_verified'
   and resulting_status='delivered') into v_verified_event;
 if not v_verified_event then
  raise exception 'Verified delivery audit event is missing';
 end if;
 if v_request.commission_policy_id is null
  or v_request.commission_rate_percent is null
  or v_request.commission_amount is null
  or v_request.courier_net_amount is null
  or v_request.quoted_fare is null
  or round(v_request.commission_amount+v_request.courier_net_amount,2)<>round(v_request.quoted_fare,2)
  or v_request.commission_amount<0 or v_request.courier_net_amount<0 then
  raise exception 'Immutable commission and courier-net snapshot is incomplete or inconsistent';
 end if;
 v_courier_key:='marsool-freelance-courier-payable:'||p_request_id::text;
 v_commission_key:='marsool-freelance-commission-revenue:'||p_request_id::text;
 select * into v_courier_entry from public.marsool_finance_ledger where source_key=v_courier_key;
 select * into v_commission_entry from public.marsool_finance_ledger where source_key=v_commission_key;
 if (v_courier_entry.id is null)<>(v_commission_entry.id is null) then
  raise exception 'Settlement ledger is incomplete: courier payable and commission entries must exist together';
 end if;
 if v_courier_entry.id is not null and (
  v_courier_entry.request_id<>p_request_id
  or v_courier_entry.assignment_id<>v_assignment.id
  or v_courier_entry.courier_user_id<>v_assignment.courier_user_id
  or v_courier_entry.courier_kind<>'freelance'
  or v_courier_entry.entry_kind<>'freelance_courier_payable'
  or v_courier_entry.amount is distinct from v_request.courier_net_amount
  or v_courier_entry.currency_code is distinct from v_request.currency_code
  or v_commission_entry.request_id<>p_request_id
  or v_commission_entry.assignment_id<>v_assignment.id
  or v_commission_entry.courier_user_id is not null
  or v_commission_entry.courier_kind<>'freelance'
  or v_commission_entry.entry_kind<>'platform_commission_revenue'
  or v_commission_entry.amount is distinct from v_request.commission_amount
  or v_commission_entry.currency_code is distinct from v_request.currency_code
 ) then raise exception 'Existing settlement ledger entries conflict with the immutable delivery snapshot'; end if;
 return jsonb_build_object(
  'request_id',p_request_id,'assignment_id',v_assignment.id,
  'courier_user_id',v_assignment.courier_user_id,
  'gross_customer_fare',v_request.quoted_fare,
  'commission_policy_id',v_request.commission_policy_id,
  'commission_rate_percent',v_request.commission_rate_percent,
  'platform_commission',v_request.commission_amount,
  'courier_net_payable',v_request.courier_net_amount,
  'currency_code',v_request.currency_code,
  'courier_payable_entry_exists',v_courier_entry.id is not null,
  'commission_entry_exists',v_commission_entry.id is not null,
  'eligible_for_approval',v_courier_entry.id is null and v_commission_entry.id is null,
  'cash_collected',false,'cash_paid',false,
  'note','Preview only. Approval records positive accrual entries; it does not collect customer cash or pay the courier.'
 );
end;
$function$;

create or replace function public.marsool_support_approve_freelance_payable(
 p_request_id uuid
) returns jsonb
language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=(select auth.uid());
 v_request public.marsool_delivery_requests%rowtype;
 v_assignment public.marsool_dispatch_assignments%rowtype;
 v_verification private.marsool_delivery_verification%rowtype;
 v_courier_entry public.marsool_finance_ledger%rowtype;
 v_commission_entry public.marsool_finance_ledger%rowtype;
 v_courier_key text;
 v_commission_key text;
 v_event_key text;
 v_courier_entry_id uuid;
 v_commission_entry_id uuid;
begin
 if v_actor is null or not public.admin_check_platform_permission('support.manage') then
  raise exception 'Marsool support management permission required' using errcode='42501';
 end if;
 if p_request_id is null then raise exception 'Request id is required'; end if;
 -- Parent request lock serializes approvals and prevents duplicate posting.
 select * into v_request from public.marsool_delivery_requests
 where id=p_request_id for update;
 if not found then raise exception 'Marsool request not found'; end if;
 v_courier_key:='marsool-freelance-courier-payable:'||p_request_id::text;
 v_commission_key:='marsool-freelance-commission-revenue:'||p_request_id::text;
 v_event_key:='marsool-freelance-settlement-approved:'||p_request_id::text;
 select * into v_courier_entry from public.marsool_finance_ledger where source_key=v_courier_key;
 select * into v_commission_entry from public.marsool_finance_ledger where source_key=v_commission_key;
 if v_courier_entry.id is not null or v_commission_entry.id is not null then
  if v_courier_entry.id is null or v_commission_entry.id is null
   or v_courier_entry.entry_kind<>'freelance_courier_payable'
   or v_commission_entry.entry_kind<>'platform_commission_revenue'
   or v_courier_entry.request_id<>p_request_id
   or v_commission_entry.request_id<>p_request_id
   or v_courier_entry.amount is distinct from v_request.courier_net_amount
   or v_commission_entry.amount is distinct from v_request.commission_amount
   or v_courier_entry.assignment_id is distinct from v_commission_entry.assignment_id
   or v_courier_entry.courier_user_id is distinct from v_assignment.courier_user_id
   or v_courier_entry.courier_kind<>'freelance'
   or v_commission_entry.courier_user_id is not null
   or v_commission_entry.courier_kind<>'freelance'
   or v_courier_entry.currency_code is distinct from v_request.currency_code
   or v_commission_entry.currency_code is distinct from v_request.currency_code then
   raise exception 'Existing freelance settlement entries are incomplete or conflict with the immutable request snapshot';
  end if;
  if not exists(select 1 from public.marsool_dispatch_events
   where request_id=p_request_id and event_type='freelance_settlement_approved'
    and idempotency_key=v_event_key) then
   raise exception 'Settlement entries exist without their matching approval audit event';
  end if;
  return jsonb_build_object('request_id',p_request_id,
   'courier_payable_entry_id',v_courier_entry.id,
   'commission_entry_id',v_commission_entry.id,
   'courier_payable',v_courier_entry.amount,
   'platform_commission',v_commission_entry.amount,
   'currency_code',v_request.currency_code,
   'payable_status','unpaid','cash_collected',false,'cash_paid',false,'replayed',true);
 end if;
 if v_request.request_status<>'delivered' then
  raise exception 'Request must be delivered before payable approval';
 end if;
 select * into v_assignment from public.marsool_dispatch_assignments
 where request_id=p_request_id and courier_kind='freelance'
  and assignment_status='completed' order by responded_at desc limit 1 for update;
 if not found then raise exception 'Completed freelance assignment is required'; end if;
 select * into v_verification from private.marsool_delivery_verification
 where request_id=p_request_id for share;
 if not found or v_verification.consumed_at is null then
  raise exception 'Customer delivery code must be verified before payable approval';
 end if;
 if not exists(select 1 from public.marsool_dispatch_events
  where request_id=p_request_id and assignment_id=v_assignment.id
   and event_type='freelance_delivery_code_verified' and resulting_status='delivered') then
  raise exception 'Verified delivery audit event is missing';
 end if;
 if v_request.commission_policy_id is null
  or v_request.commission_rate_percent is null
  or v_request.commission_amount is null
  or v_request.courier_net_amount is null
  or v_request.quoted_fare is null
  or round(v_request.commission_amount+v_request.courier_net_amount,2)<>round(v_request.quoted_fare,2)
  or v_request.commission_amount<0 or v_request.courier_net_amount<0 then
  raise exception 'Immutable commission and courier-net snapshot is incomplete or inconsistent';
 end if;
 insert into public.marsool_finance_ledger(
  request_id,assignment_id,courier_user_id,company_contract_id,
  courier_kind,entry_kind,amount,currency_code,source_key,terms_snapshot
 ) values(
  p_request_id,v_assignment.id,v_assignment.courier_user_id,null,
  'freelance','freelance_courier_payable',v_request.courier_net_amount,
  v_request.currency_code,v_courier_key,
  jsonb_build_object('accounting_convention','positive_amount_is_unpaid_courier_payable',
   'payable_status','unpaid','cash_paid',false,'cash_collected',false,
   'request_id',p_request_id,'assignment_id',v_assignment.id,
   'gross_customer_fare',v_request.quoted_fare,
   'commission_policy_id',v_request.commission_policy_id,
   'commission_rate_percent',v_request.commission_rate_percent,
   'platform_commission',v_request.commission_amount,
   'courier_net_payable',v_request.courier_net_amount,
   'delivery_verification','customer_delivery_code')
 ) returning id into v_courier_entry_id;
 insert into public.marsool_finance_ledger(
  request_id,assignment_id,courier_user_id,company_contract_id,
  courier_kind,entry_kind,amount,currency_code,source_key,terms_snapshot
 ) values(
  p_request_id,v_assignment.id,null,null,
  'freelance','platform_commission_revenue',v_request.commission_amount,
  v_request.currency_code,v_commission_key,
  jsonb_build_object('accounting_convention','positive_amount_is_platform_commission_accrual',
   'cash_collected',false,'request_id',p_request_id,
   'gross_customer_fare',v_request.quoted_fare,
   'commission_policy_id',v_request.commission_policy_id,
   'commission_rate_percent',v_request.commission_rate_percent,
   'platform_commission',v_request.commission_amount,
   'courier_net_payable',v_request.courier_net_amount,
   'delivery_verification','customer_delivery_code')
 ) returning id into v_commission_entry_id;
 insert into public.marsool_dispatch_events(
  request_id,assignment_id,actor_user_id,event_type,previous_status,resulting_status,
  event_details,idempotency_key
 ) values(
  p_request_id,v_assignment.id,v_actor,'freelance_settlement_approved',
  'delivered','delivered',
  jsonb_build_object('courier_payable_entry_id',v_courier_entry_id,
   'commission_entry_id',v_commission_entry_id,
   'courier_payable',v_request.courier_net_amount,
   'platform_commission',v_request.commission_amount,
   'gross_customer_fare',v_request.quoted_fare,
   'currency_code',v_request.currency_code,
   'payable_status','unpaid','cash_collected',false,'cash_paid',false),
  v_event_key
 );
 return jsonb_build_object('request_id',p_request_id,
  'courier_payable_entry_id',v_courier_entry_id,
  'commission_entry_id',v_commission_entry_id,
  'courier_payable',v_request.courier_net_amount,
  'platform_commission',v_request.commission_amount,
  'currency_code',v_request.currency_code,
  'payable_status','unpaid','cash_collected',false,'cash_paid',false,'replayed',false);
end;
$function$;

create or replace function public.marsool_freelance_get_my_payables()
returns table(
 request_id uuid,assignment_id uuid,entry_id uuid,amount numeric,
 currency_code text,payable_status text,created_at timestamptz
)
language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=(select auth.uid());
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='42501'; end if;
 return query
 select l.request_id,l.assignment_id,l.id,l.amount,l.currency_code,
  coalesce(l.terms_snapshot->>'payable_status','unpaid'),l.created_at
 from public.marsool_finance_ledger l
 where l.courier_user_id=v_actor and l.courier_kind='freelance'
  and l.entry_kind='freelance_courier_payable'
 order by l.created_at desc limit 100;
end;
$function$;

revoke all on function public.marsool_support_preview_freelance_settlement(uuid) from public,anon;
revoke all on function public.marsool_support_approve_freelance_payable(uuid) from public,anon;
revoke all on function public.marsool_freelance_get_my_payables() from public,anon;
grant execute on function public.marsool_support_preview_freelance_settlement(uuid) to authenticated;
grant execute on function public.marsool_support_approve_freelance_payable(uuid) to authenticated;
grant execute on function public.marsool_freelance_get_my_payables() to authenticated;

comment on function public.marsool_support_preview_freelance_settlement(uuid) is
 'Read-only preview of freelance courier payable and platform commission after customer-code-verified delivery.';
comment on function public.marsool_support_approve_freelance_payable(uuid) is
 'Atomically accrues freelance courier payable and platform commission after verified delivery; does not collect or pay cash.';
comment on function public.marsool_freelance_get_my_payables() is
 'Returns only the authenticated freelance courier own approved payable accruals; no payout is implied.';
