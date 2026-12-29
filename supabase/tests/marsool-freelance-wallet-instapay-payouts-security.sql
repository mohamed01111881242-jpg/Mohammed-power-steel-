\set ON_ERROR_STOP on
begin;
do $security$
declare x oid; d text;
begin
 x:=to_regprocedure('public.marsool_freelance_request_payout(uuid,text,text,text,text,text)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or has_function_privilege('anon',x,'EXECUTE')
  or not has_function_privilege('authenticated',x,'EXECUTE') then
  raise exception 'Courier payout request RPC ACL failed';
 end if;
 x:=to_regprocedure('public.marsool_freelance_get_my_payouts()');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or has_function_privilege('anon',x,'EXECUTE') then raise exception 'Courier payout read RPC ACL failed'; end if;
 x:=to_regprocedure('public.marsool_support_get_freelance_payout_queue()');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or has_function_privilege('anon',x,'EXECUTE') then raise exception 'Support payout queue ACL failed'; end if;
 x:=to_regprocedure('public.marsool_support_update_freelance_payout(uuid,text,text,text)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or has_function_privilege('anon',x,'EXECUTE') then raise exception 'Support payout update ACL failed'; end if;
 if has_table_privilege('authenticated','private.marsool_freelance_payout_requests','SELECT')
  or has_table_privilege('authenticated','private.marsool_freelance_payout_requests','INSERT')
  or has_table_privilege('authenticated','private.marsool_freelance_payout_events','SELECT') then
  raise exception 'Payout records and audit events must remain server-only';
 end if;
 if not exists(select 1 from pg_trigger where tgname='marsool_freelance_payout_events_append_only' and not tgisinternal) then
  raise exception 'Payout audit log must be append-only';
 end if;
 d:=pg_get_functiondef(to_regprocedure('public.marsool_support_update_freelance_payout(uuid,text,text,text)'));
 if position('A real transfer reference is required' in d)=0
  or position('money_moved_by_platform_api' in d)=0 then
  raise exception 'Payout cannot be marked paid without manual transfer reference and must not claim API transfer';
 end if;
 d:=pg_get_functiondef(to_regprocedure('public.marsool_freelance_request_payout(uuid,text,text,text,text,text)'));
 if position('courier_user_id=v_actor' in d)=0
  or position('freelance_courier_payable' in d)=0
  or position('A payout request already exists' in d)=0 then
  raise exception 'Payout request must be courier-scoped and duplicate-safe';
 end if;
end
$security$;

insert into auth.users(id) values
 ('93600000-0000-4000-8000-000000000001'),
 ('93600000-0000-4000-8000-000000000002')
on conflict(id) do nothing;
insert into public.marsool_courier_profiles(user_id,courier_kind,approval_status,account_status)
values('93600000-0000-4000-8000-000000000001','freelance','approved','active')
on conflict(user_id) do nothing;
insert into public.marsool_delivery_requests(
 id,customer_user_id,request_status,request_kind,origin_snapshot,destination_snapshot,
 shipment_details,idempotency_key,quoted_fare,quoted_distance_km
) values(
 '93620000-0000-4000-8000-000000000001','93600000-0000-4000-8000-000000000002',
 'delivered','parcel','{}','{}','{}','payout-test-request',125,5
) on conflict(id) do nothing;
insert into public.marsool_dispatch_assignments(
 id,request_id,courier_user_id,courier_kind,assignment_status,offered_at,expires_at,
 responded_at,idempotency_key
) values(
 '93630000-0000-4000-8000-000000000001','93620000-0000-4000-8000-000000000001',
 '93600000-0000-4000-8000-000000000001','freelance','completed',
 now()-interval '2 minutes',now()+interval '1 hour',now(),'payout-test-assignment'
) on conflict(id) do nothing;
insert into public.marsool_finance_ledger(
 id,request_id,assignment_id,courier_user_id,company_contract_id,courier_kind,
 entry_kind,amount,currency_code,source_key,terms_snapshot
) values (
 '93610000-0000-4000-8000-000000000001',
 '93620000-0000-4000-8000-000000000001',
 '93630000-0000-4000-8000-000000000001',
 '93600000-0000-4000-8000-000000000001',null,'freelance',
 'freelance_courier_payable',125,'EGP','payout-test-ledger-entry',
 '{"payable_status":"unpaid"}'
) on conflict(id) do nothing;

set local role authenticated;
select set_config('request.jwt.claim.sub','93600000-0000-4000-8000-000000000001',true);
do $runtime$
declare v jsonb; n integer; v_id uuid;
begin
 v:=public.marsool_freelance_request_payout(
  '93610000-0000-4000-8000-000000000001','ewallet','vodafone_cash',
  '01012345678','Test Courier','wallet-payout-test-0001'
 );
 if v->>'status'<>'requested' or v->>'automatic_transfer'<>'false' then
  raise exception 'Wallet payout request did not remain a manual request';
 end if;
 v_id:=(v->>'payout_request_id')::uuid;
 select count(*) into n from public.marsool_freelance_get_my_payouts()
 where payout_request_id=v_id and status='requested' and amount=125;
 if n<>1 then raise exception 'Courier cannot read their own wallet payout request'; end if;
 v:=public.marsool_freelance_request_payout(
  '93610000-0000-4000-8000-000000000001','ewallet','vodafone_cash',
  '01012345678','Test Courier','wallet-payout-test-0001'
 );
 if v->>'replayed'<>'true' or (v->>'payout_request_id')::uuid<>v_id then
  raise exception 'Payout idempotency replay failed';
 end if;
 begin
  perform public.marsool_freelance_request_payout(
   '93610000-0000-4000-8000-000000000001','instapay',null,
   'not-an-ipa','Test Courier','wallet-payout-test-invalid');
  raise exception 'Invalid InstaPay IPA unexpectedly accepted';
 exception when others then
  if position('valid InstaPay IPA' in sqlerrm)=0 then raise; end if;
 end;
 begin
  perform public.marsool_freelance_request_payout(
   '93610000-0000-4000-8000-000000000001','ewallet','vodafone_cash',
   '01012345678','Test Courier','wallet-payout-test-duplicate');
  raise exception 'Duplicate active payout unexpectedly accepted';
 exception when others then
  if position('A payout request already exists' in sqlerrm)=0 then raise; end if;
 end;
end
$runtime$;
rollback;
