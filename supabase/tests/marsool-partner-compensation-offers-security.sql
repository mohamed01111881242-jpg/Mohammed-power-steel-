-- Disposable schema/ACL/function-contract and immutable-term regression.
\set ON_ERROR_STOP on
do $test$
declare x oid; d text;
begin
 x:=to_regprocedure('public.marsool_support_set_partner_compensation_offer(uuid,numeric,text,jsonb,timestamptz,text)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
 or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=x),false)
 or has_function_privilege('anon',x,'EXECUTE') or not has_function_privilege('authenticated',x,'EXECUTE') then
  raise exception 'Support compensation RPC security contract failed';
 end if;
 x:=to_regprocedure('public.marsool_partner_respond_assistance(uuid,boolean,text)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
 or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=x),false)
 or has_function_privilege('anon',x,'EXECUTE') or not has_function_privilege('authenticated',x,'EXECUTE') then
  raise exception 'Partner response RPC security contract failed';
 end if;
 if has_table_privilege('authenticated','public.marsool_partner_assistance_offers','SELECT')
 or has_table_privilege('authenticated','public.marsool_partner_assistance_offers','INSERT')
 or has_table_privilege('authenticated','public.marsool_partner_assistance_offers','UPDATE')
 or has_table_privilege('anon','public.marsool_partner_assistance_offers','SELECT') then
  raise exception 'Compensation offers must remain inaccessible to direct client access';
 end if;
 d:=pg_get_functiondef('public.marsool_partner_respond_compensation_offer(uuid,integer,boolean,text)'::regprocedure);
 if position('p_offer_id' in d)=0 or position('p_offer_version' in d)=0
    or position('offer_version' in d)=0 or position('compensation_agreed' in d)=0
    or position('requested_accept' in d)=0
    or position('customer_approval_pending' in d)=0
    or position('awaiting_customer_consent' in d)=0 then
  raise exception 'Exact partner response must bind the immutable offer, decision and customer-consent gate';
 end if;
 d:=pg_get_functiondef('public.marsool_partner_respond_assistance(uuid,boolean,text)'::regprocedure);
 if position('marsool_partner_respond_compensation_offer' in d)=0 then
  raise exception 'Legacy partner response must delegate to exact-offer acceptance';
 end if;
 if not exists(select 1 from pg_trigger where tgname='marsool_compensation_offer_terms_immutable' and not tgisinternal) then
  raise exception 'Immutable offer terms trigger missing';
 end if;
end
$test$;
begin;
insert into auth.users(id) values('95100000-0000-4000-8000-000000000001') on conflict(id) do nothing;
insert into public.marsool_courier_profiles(user_id,courier_kind,approval_status,account_status)
values('95100000-0000-4000-8000-000000000001','freelance','approved','active') on conflict(user_id) do nothing;
insert into public.marsool_delivery_requests(id,customer_user_id,request_status,origin_snapshot,destination_snapshot,idempotency_key)
values('96100000-0000-4000-8000-000000000001','95100000-0000-4000-8000-000000000001','accepted','{}','{}','comp-offer-integrity-request') on conflict(id) do nothing;
insert into public.marsool_dispatch_assignments(id,request_id,courier_user_id,courier_kind,assignment_status,expires_at,idempotency_key)
values('97100000-0000-4000-8000-000000000001','96100000-0000-4000-8000-000000000001','95100000-0000-4000-8000-000000000001','freelance','accepted',now()+interval '1 hour','comp-offer-integrity-assignment') on conflict(id) do nothing;
insert into public.marsool_partner_assistance(id,request_id,primary_assignment_id,primary_courier_user_id,requested_reason,assistance_status,selected_partner_user_id,selected_by_support_user_id,offered_at,offer_expires_at,idempotency_key)
values('98100000-0000-4000-8000-000000000001','96100000-0000-4000-8000-000000000001','97100000-0000-4000-8000-000000000001','95100000-0000-4000-8000-000000000001','Integrity test assistance','offered','95100000-0000-4000-8000-000000000001','95100000-0000-4000-8000-000000000001',now(),now()+interval '1 hour','comp-offer-integrity-assistance') on conflict(id) do nothing;
insert into public.marsool_partner_assistance_offers(id,assistance_id,partner_user_id,offer_version,amount,currency_code,terms_snapshot,expires_at,created_by,idempotency_key)
values('99100000-0000-4000-8000-000000000001','98100000-0000-4000-8000-000000000001','95100000-0000-4000-8000-000000000001',1,75,'EGP','{"schema_version":1,"offer_version":1,"amount":75,"currency_code":"EGP","support_terms":{"reason":"heavy load"}}',now()+interval '1 hour','95100000-0000-4000-8000-000000000001','comp-offer-integrity-key');
do $immutable$
begin
 begin
  update public.marsool_partner_assistance_offers set amount=90 where id='99100000-0000-4000-8000-000000000001';
  raise exception 'Immutable offer amount changed';
 exception when others then if sqlerrm='Immutable offer amount changed' then raise; end if; end;
 update public.marsool_partner_assistance_offers set offer_status='declined' where id='99100000-0000-4000-8000-000000000001';
 if (select amount from public.marsool_partner_assistance_offers where id='99100000-0000-4000-8000-000000000001')<>75 then raise exception 'Status transition mutated offer amount'; end if;
end
$immutable$;
rollback;
