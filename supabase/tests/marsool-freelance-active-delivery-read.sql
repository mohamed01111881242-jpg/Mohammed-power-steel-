\set ON_ERROR_STOP on
begin;
do $security$
declare x oid; d text;
begin
 x:=to_regprocedure('public.marsool_get_my_freelance_active_delivery()');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=x),false)
  or has_function_privilege('anon',x,'EXECUTE')
  or not has_function_privilege('authenticated',x,'EXECUTE') then
  raise exception 'Freelance active-delivery read RPC ACL failed';
 end if;
 if has_table_privilege('authenticated','public.marsool_dispatch_assignments','SELECT')
  or has_table_privilege('authenticated','public.marsool_delivery_requests','SELECT') then
  raise exception 'Courier direct access to request/assignment tables must remain closed';
 end if;
 d:=pg_get_functiondef(x);
 if position('courier_user_id=v_actor' in d)=0
  or position('assignment_status=''accepted''' in d)=0
  or position('request_status' in d)=0 then
  raise exception 'Active-delivery RPC must be restricted to own accepted freelance assignments';
 end if;
 x:=to_regprocedure('public.marsool_freelance_mark_picked_up(uuid,text)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or has_function_privilege('anon',x,'EXECUTE') then raise exception 'Pickup transition ACL failed'; end if;
 x:=to_regprocedure('public.marsool_freelance_mark_in_transit(uuid,text)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or has_function_privilege('anon',x,'EXECUTE') then raise exception 'Transit transition ACL failed'; end if;
 x:=to_regprocedure('public.marsool_customer_get_my_delivery_tracking(uuid)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or has_function_privilege('anon',x,'EXECUTE') then raise exception 'Customer delivery tracking ACL failed'; end if;
end
$security$;
insert into auth.users(id) values
 ('95500000-0000-4000-8000-000000000001'),
 ('95500000-0000-4000-8000-000000000002')
on conflict(id) do nothing;
insert into public.marsool_courier_profiles(user_id,courier_kind,approval_status,account_status) values
 ('95500000-0000-4000-8000-000000000001','freelance','approved','active'),
 ('95500000-0000-4000-8000-000000000002','freelance','approved','active')
on conflict(user_id) do nothing;
insert into public.marsool_presence(courier_user_id,is_available,last_latitude,last_longitude,last_location_at,heartbeat_at)
values('95500000-0000-4000-8000-000000000001',true,30.05,31.25,now(),now())
on conflict(courier_user_id) do update set is_available=true,last_latitude=30.05,last_longitude=31.25,last_location_at=now(),heartbeat_at=now();
insert into public.marsool_delivery_requests(id,customer_user_id,request_status,request_kind,origin_snapshot,destination_snapshot,shipment_details,idempotency_key,quoted_fare,quoted_distance_km) values
 ('96500000-0000-4000-8000-000000000001','95500000-0000-4000-8000-000000000002','accepted','parcel','{"address":"Exact pickup"}','{"address":"Exact dropoff"}','{"category":"parcel"}','active-read-request',35,4)
on conflict(id) do nothing;
-- Runtime fixture must carry the same immutable commission snapshot required
-- of every real quoted request before it can enter an execution state.
insert into public.marsool_commission_policies(
 id,policy_name,policy_version,commission_rate_percent,currency_code,is_active,created_by
) values (
 '98500000-0000-4000-8000-000000000001','runtime-fixture',1,10,'EGP',false,
 '95500000-0000-4000-8000-000000000002'
) on conflict(id) do nothing;
update public.marsool_delivery_requests
set commission_policy_id='98500000-0000-4000-8000-000000000001',
 commission_rate_percent=10,commission_amount=3.50,courier_net_amount=31.50
where id='96500000-0000-4000-8000-000000000001';
insert into public.marsool_dispatch_assignments(id,request_id,courier_user_id,courier_kind,assignment_status,offered_at,expires_at,responded_at,idempotency_key) values
 ('97500000-0000-4000-8000-000000000001','96500000-0000-4000-8000-000000000001','95500000-0000-4000-8000-000000000001','freelance','accepted',now()-interval '1 minute',now()+interval '1 hour',now(),'active-read-assignment')
on conflict(id) do nothing;
set local role authenticated;
select set_config('request.jwt.claim.sub','95500000-0000-4000-8000-000000000001',true);
do $runtime$
declare n integer; v_origin jsonb; v_status text;
begin
 select count(*),(array_agg(origin_snapshot))[1] into n,v_origin
 from public.marsool_get_my_freelance_active_delivery();
 if n<>1 or v_origin->>'address'<>'Exact pickup' then
  raise exception 'Accepted courier must see own exact pickup and delivery details';
 end if;
 perform public.marsool_freelance_mark_picked_up('96500000-0000-4000-8000-000000000001','pickup-runtime-key-001');
 perform public.marsool_freelance_mark_picked_up('96500000-0000-4000-8000-000000000001','pickup-runtime-key-001');
 perform public.marsool_freelance_mark_in_transit('96500000-0000-4000-8000-000000000001','transit-runtime-key-001');
 select request_status into v_status from public.marsool_get_my_freelance_active_delivery()
 where request_id='96500000-0000-4000-8000-000000000001';
 if v_status<>'in_transit' then
  raise exception 'Courier pickup and transit state transitions failed';
 end if;
end
$runtime$;
select set_config('request.jwt.claim.sub','95500000-0000-4000-8000-000000000002',true);
do $runtime$
declare n integer; v jsonb;
begin
 select count(*) into n from public.marsool_get_my_freelance_active_delivery();
 if n<>0 then raise exception 'Another courier must not see this assignment'; end if;
 v:=public.marsool_customer_get_my_delivery_tracking('96500000-0000-4000-8000-000000000001');
 if v->>'request_status'<>'in_transit' or v->>'location_available'<>'true'
   or (v->>'latitude')::numeric<>30.05 or (v->>'longitude')::numeric<>31.25 then
  raise exception 'Only the order customer should receive fresh assigned courier location after acceptance';
 end if;
end
$runtime$;
rollback;
