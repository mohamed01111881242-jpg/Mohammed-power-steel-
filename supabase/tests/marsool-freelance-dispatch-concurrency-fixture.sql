insert into auth.users(id) values('95400000-0000-4000-8000-000000000001') on conflict(id) do nothing;
insert into public.marsool_commission_policies(
 id,policy_name,policy_version,commission_rate_percent,created_by,is_active
) values('96400000-0000-4000-8000-000000000099','Dispatch concurrency commission',1,10,
 '95400000-0000-4000-8000-000000000001',true)
on conflict(id) do update set is_active=true;

insert into public.marsool_courier_profiles(user_id,courier_kind,approval_status,account_status)
values('95400000-0000-4000-8000-000000000001','freelance','approved','active')
on conflict(user_id) do update set courier_kind='freelance',approval_status='approved',account_status='active';
insert into public.marsool_presence(courier_user_id,is_available,last_latitude,last_longitude,last_location_at,heartbeat_at)
values('95400000-0000-4000-8000-000000000001',true,30.0500000,31.2500000,now(),now())
on conflict(courier_user_id) do update set is_available=true,last_latitude=30.0500000,last_longitude=31.2500000,last_location_at=now(),heartbeat_at=now();
insert into public.marsool_delivery_requests(
 id,customer_user_id,request_status,request_kind,origin_snapshot,destination_snapshot,
 shipment_details,quoted_distance_km,quoted_fare,commission_policy_id,commission_rate_percent,commission_amount,courier_net_amount,idempotency_key,next_dispatch_at,dispatch_round,dispatch_exhausted
) values
 ('96400000-0000-4000-8000-000000000001','95400000-0000-4000-8000-000000000001','open','parcel',
  '{"address":"Concurrency pickup A","latitude":30.05,"longitude":31.25,"city":"Cairo"}',
  '{"address":"Concurrency dropoff A","latitude":30.06,"longitude":31.26,"city":"Cairo"}',
  '{"category":"test"}',2,25,'96400000-0000-4000-8000-000000000099',10,2.50,22.50,'dispatch-concurrency-request-a',now()-interval '1 minute',0,false),
 ('96400000-0000-4000-8000-000000000002','95400000-0000-4000-8000-000000000001','open','parcel',
  '{"address":"Concurrency pickup B","latitude":30.05,"longitude":31.25,"city":"Cairo"}',
  '{"address":"Concurrency dropoff B","latitude":30.07,"longitude":31.27,"city":"Cairo"}',
  '{"category":"test"}',2,25,'96400000-0000-4000-8000-000000000099',10,2.50,22.50,'dispatch-concurrency-request-b',now()-interval '1 minute',0,false)
on conflict(id) do update set request_status='open',quoted_distance_km=2,quoted_fare=25,
 commission_policy_id='96400000-0000-4000-8000-000000000099',commission_rate_percent=10,commission_amount=2.50,courier_net_amount=22.50,
 next_dispatch_at=now()-interval '1 minute',dispatch_round=0,dispatch_exhausted=false;
