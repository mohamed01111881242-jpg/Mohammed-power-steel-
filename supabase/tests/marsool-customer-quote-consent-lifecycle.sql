\set ON_ERROR_STOP on
begin;
do $security$
declare x oid;
begin
 x:=to_regprocedure('public.marsool_admin_create_pricing_policy(text,text,text,numeric,numeric,timestamptz,timestamptz,integer)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
   or has_function_privilege('anon',x,'EXECUTE') then raise exception 'Pricing policy admin ACL failed'; end if;
 x:=to_regprocedure('public.marsool_support_quote_customer_request(uuid,uuid,numeric,jsonb,text)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
   or has_function_privilege('anon',x,'EXECUTE') then raise exception 'Support quote RPC ACL failed'; end if;
 if position('city_code' in pg_get_functiondef(x))=0
   or position('per_km_rate' in pg_get_functiondef(x))=0
   or position('minimum_fare' in pg_get_functiondef(x))=0
   or position('reviewed_by_user_id' in pg_get_functiondef(x))=0
   or position('route_distance_km' in pg_get_functiondef(x))=0
   or position('within_city' in pg_get_functiondef(x))=0
   or position('between_cities' in pg_get_functiondef(x))=0
   or position('p_per_km_rate<=0' in pg_get_functiondef(to_regprocedure('public.marsool_admin_create_pricing_policy(text,text,text,numeric,numeric,timestamptz,timestamptz,integer)')))=0
   or position('p_minimum_fare<=0' in pg_get_functiondef(to_regprocedure('public.marsool_admin_create_pricing_policy(text,text,text,numeric,numeric,timestamptz,timestamptz,integer)')))=0 then
  raise exception 'Quote must enforce city policy and per-kilometer plus minimum pricing';
 end if;
 x:=to_regprocedure('public.marsool_customer_confirm_quote(uuid,text)');
 if x is null or not has_function_privilege('authenticated',x,'EXECUTE')
   or has_function_privilege('anon',x,'EXECUTE') then raise exception 'Customer quote confirmation ACL failed'; end if;
 x:=to_regprocedure('public.marsool_customer_cancel_unassigned_request(uuid,text)');
 if x is null or not has_function_privilege('authenticated',x,'EXECUTE')
   or has_function_privilege('anon',x,'EXECUTE') then raise exception 'Customer cancellation ACL failed'; end if;
 if has_table_privilege('authenticated','public.marsool_delivery_quote_events','SELECT')
   or has_table_privilege('authenticated','public.marsool_delivery_quote_events','INSERT')
   or has_table_privilege('anon','public.marsool_delivery_quote_events','SELECT') then
  raise exception 'Quote audit events must remain server-only';
 end if;
 x:=to_regprocedure('public.marsool_support_get_pending_customer_requests()');
 if x is null or not (select prosecdef from pg_proc where oid=x)
   or has_function_privilege('anon',x,'EXECUTE') then raise exception 'Support pending request queue ACL failed'; end if;
 x:=to_regprocedure('public.marsool_support_quote_customer_request(uuid,uuid,numeric,jsonb,text)');
 if position('origin_latitude' in pg_get_functiondef(x))=0
   or position('destination_longitude' in pg_get_functiondef(x))=0 then
  raise exception 'Support quote must persist verified route coordinates for dispatch';
 end if;
 if not exists(select 1 from pg_trigger where tgname='marsool_delivery_quote_events_append_only' and not tgisinternal) then
  raise exception 'Quote audit events must be append-only';
 end if;
 x:=to_regprocedure('public.marsool_admin_get_pricing_policies()');
 if x is null or not (select prosecdef from pg_proc where oid=x)
   or has_function_privilege('anon',x,'EXECUTE') then raise exception 'Admin pricing policy read ACL failed'; end if;
 x:=to_regprocedure('public.marsool_support_get_active_pricing_policies()');
 if x is null or not (select prosecdef from pg_proc where oid=x)
   or has_function_privilege('anon',x,'EXECUTE') then raise exception 'Support active pricing policy read ACL failed'; end if;
end
$security$;
insert into auth.users(id) values('95300000-0000-4000-8000-000000000001') on conflict(id) do nothing;
insert into public.marsool_pricing_policies(id,policy_name,journey_scope,city_code,base_fare,per_km_rate,minimum_fare,currency_code,effective_from,policy_version,is_active,created_by)
values('96400000-0000-4000-8000-000000000001','Disposable quote consent test','within_city','Cairo',10,5,20,'EGP',now()-interval '1 hour',1,false,'95300000-0000-4000-8000-000000000001')
on conflict(id) do nothing;
insert into public.marsool_delivery_requests(id,customer_user_id,request_status,request_kind,origin_snapshot,destination_snapshot,shipment_details,idempotency_key,quoted_distance_km,quoted_fare,pricing_policy_id)
values('96300000-0000-4000-8000-000000000001','95300000-0000-4000-8000-000000000001','quoted','parcel','{"address":"A"}','{"address":"B"}','{}','quote-confirm-test',3.5,50,'96400000-0000-4000-8000-000000000001')
on conflict(id) do update set request_status='quoted',quoted_distance_km=3.5,quoted_fare=50,pricing_policy_id='96400000-0000-4000-8000-000000000001';
-- The disposable replay may contain a commission policy from a preceding fixture.
-- Isolate this quote test's single active policy inside its transaction.
update public.marsool_commission_policies set is_active=false where is_active;
insert into public.marsool_commission_policies(
 id,policy_name,policy_version,commission_rate_percent,created_by,is_active
) values('96410000-0000-4000-8000-000000000001','Quote consent runtime commission',1,10,
 '95300000-0000-4000-8000-000000000001',true)
on conflict(id) do nothing;
insert into public.marsool_delivery_quote_events(
 request_id,actor_user_id,pricing_policy_id,quoted_distance_km,quoted_fare,
 route_snapshot,pricing_snapshot,idempotency_key
) values(
 '96300000-0000-4000-8000-000000000001','95300000-0000-4000-8000-000000000001',
 '96400000-0000-4000-8000-000000000001',3.5,50,
 '{"provider":"runtime-test","route_reference":"quote-consent","route_distance_km":3.5}',
 '{"policy_version":1}','quote-consent-commission-snapshot'
);

set local role authenticated;
select set_config('request.jwt.claim.sub','95300000-0000-4000-8000-000000000001',true);
do $runtime$
declare v jsonb;
begin
 v:=public.marsool_customer_confirm_quote('96300000-0000-4000-8000-000000000001','confirm-quote-test-001');
 if v->>'status'<>'open' then raise exception 'Customer explicit quote confirmation did not open request'; end if;
 v:=public.marsool_customer_cancel_unassigned_request('96300000-0000-4000-8000-000000000001','cancel-quote-test-001');
 if v->>'status'<>'cancelled' then raise exception 'Customer could not cancel unassigned request'; end if;
end
$runtime$;
rollback;
