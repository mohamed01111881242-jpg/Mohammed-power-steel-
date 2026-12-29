\set ON_ERROR_STOP on
begin;
do $security$
declare x oid;
begin
 x:=to_regprocedure('public.marsool_admin_create_commission_policy(text,integer,numeric)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or has_function_privilege('anon',x,'EXECUTE')
  or not has_function_privilege('authenticated',x,'EXECUTE') then
  raise exception 'Commission policy create RPC ACL failed';
 end if;
 x:=to_regprocedure('public.marsool_admin_activate_commission_policy(uuid)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or has_function_privilege('anon',x,'EXECUTE') then
  raise exception 'Commission policy activation RPC ACL failed';
 end if;
 x:=to_regprocedure('public.marsool_admin_get_commission_policies()');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or has_function_privilege('anon',x,'EXECUTE') then
  raise exception 'Commission policy read RPC ACL failed';
 end if;
 if has_table_privilege('authenticated','public.marsool_commission_policies','SELECT')
  or has_table_privilege('authenticated','public.marsool_commission_policies','INSERT')
  or has_table_privilege('authenticated','public.marsool_delivery_quote_events','SELECT') then
  raise exception 'Commission policies and quote ledger must remain server-only';
 end if;
 if not exists(select 1 from pg_trigger where tgname='marsool_quote_event_commission_snapshot' and not tgisinternal)
  or not exists(select 1 from pg_trigger where tgname='marsool_quote_event_commission_request_snapshot' and not tgisinternal)
  or not exists(select 1 from pg_trigger where tgname='marsool_commission_policy_terms_immutable' and not tgisinternal)
  or not exists(select 1 from pg_trigger where tgname='marsool_dispatch_requires_commission_snapshot' and not tgisinternal) then
  raise exception 'Commission snapshot or immutable policy trigger missing';
 end if;
 if position('An active administration-approved Marsool commission policy is required' in
   pg_get_functiondef(to_regprocedure('private.snapshot_marsool_commission_on_quote()')))=0 then
  raise exception 'Quote must fail closed without an active commission policy';
 end if;
end
$security$;

insert into auth.users(id) values
 ('96330000-0000-4000-8000-000000000001'),
 ('96330000-0000-4000-8000-000000000002')
on conflict(id) do nothing;
insert into public.marsool_commission_policies(id,policy_name,policy_version,commission_rate_percent,created_by)
values('97330000-0000-4000-8000-000000000001','Runtime commission test',1,12.5,'96330000-0000-4000-8000-000000000001')
on conflict(id) do nothing;
insert into public.marsool_pricing_policies(
 id,policy_name,journey_scope,city_code,base_fare,per_km_rate,minimum_fare,
 currency_code,effective_from,policy_version,is_active,created_by
) values(
 '97330000-0000-4000-8000-000000000002','Commission runtime route policy',
 'within_city','Cairo',0,5,20,'EGP',now()-interval '1 hour',1,false,
 '96330000-0000-4000-8000-000000000001'
) on conflict(id) do nothing;

insert into public.marsool_delivery_requests(id,customer_user_id,request_status,request_kind,
 origin_snapshot,destination_snapshot,shipment_details,idempotency_key,quoted_fare,currency_code)
values('98330000-0000-4000-8000-000000000001','96330000-0000-4000-8000-000000000002',
 'quoted','parcel','{}','{}','{}','commission-runtime-request',100,'EGP')
on conflict(id) do nothing;

insert into public.marsool_delivery_requests(id,customer_user_id,request_status,request_kind,
 origin_snapshot,destination_snapshot,shipment_details,idempotency_key,quoted_fare,currency_code)
values('98330000-0000-4000-8000-000000000002','96330000-0000-4000-8000-000000000002',
 'quoted','parcel','{}','{}','{}','commission-missing-snapshot',100,'EGP')
on conflict(id) do nothing;

-- Isolate this runtime fixture from any active policy left by preceding test setup.
-- The surrounding transaction rolls this temporary switch back after the test.
update public.marsool_commission_policies set is_active=false
where is_active and id<>'97330000-0000-4000-8000-000000000001';
update public.marsool_commission_policies set is_active=true
where id='97330000-0000-4000-8000-000000000001';

-- Simulate the exact server-side quote event insertion path in the disposable database.
insert into public.marsool_delivery_quote_events(
 request_id,actor_user_id,pricing_policy_id,quoted_distance_km,quoted_fare,
 route_snapshot,pricing_snapshot,idempotency_key
) values(
 '98330000-0000-4000-8000-000000000001','96330000-0000-4000-8000-000000000001',
 '97330000-0000-4000-8000-000000000002',
 2,100,'{"provider":"test","route_reference":"commission-runtime","route_distance_km":2}',
 '{"policy_version":1}','commission-runtime-quote'
);

insert into public.marsool_commission_policies(
 id,policy_name,policy_version,commission_rate_percent,created_by
) values('97330000-0000-4000-8000-000000000003','Runtime commission test',2,20,
 '96330000-0000-4000-8000-000000000001') on conflict(id) do nothing;

do $runtime$
declare v public.marsool_delivery_requests%rowtype;
begin
 begin
  update public.marsool_delivery_requests set request_status='open'
  where id='98330000-0000-4000-8000-000000000002';
  raise exception 'Dispatch unexpectedly opened without commission snapshot';
 exception when others then
  if position('cannot dispatch without a complete immutable commission snapshot' in sqlerrm)=0 then raise; end if;
 end;
 select * into v from public.marsool_delivery_requests
 where id='98330000-0000-4000-8000-000000000001';
 if v.commission_policy_id is distinct from '97330000-0000-4000-8000-000000000001'
  or v.commission_rate_percent<>12.5 or v.commission_amount<>12.50
  or v.courier_net_amount<>87.50 then
  raise exception 'Quote commission snapshot did not reconcile exactly';
 end if;
 update public.marsool_commission_policies set is_active=false
 where id='97330000-0000-4000-8000-000000000001';
 update public.marsool_commission_policies set is_active=true
 where id='97330000-0000-4000-8000-000000000003';
 select * into v from public.marsool_delivery_requests
 where id='98330000-0000-4000-8000-000000000001';
 if v.commission_policy_id is distinct from '97330000-0000-4000-8000-000000000001'
  or v.commission_rate_percent<>12.5 or v.commission_amount<>12.50
  or v.courier_net_amount<>87.50 then
  raise exception 'Activating a newer policy changed an existing request snapshot';
 end if;
 begin
  update public.marsool_commission_policies set commission_rate_percent=20
  where id='97330000-0000-4000-8000-000000000001';
  raise exception 'Immutable commission policy terms unexpectedly changed';
 exception when others then
  if position('Commission policy terms are immutable' in sqlerrm)=0 then raise; end if;
 end;
end
$runtime$;
rollback;
