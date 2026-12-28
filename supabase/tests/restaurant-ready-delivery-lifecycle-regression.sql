\set ON_ERROR_STOP on
-- Exercise the deployed function signatures on a disposable PostgreSQL database only.
select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000001',false);
do $$
declare v_child uuid;v_count integer;
begin
 select id into v_child from public.service_requests
 where parent_request_id='40000000-0000-4000-8000-000000000001' and request_type='delivery';
 if v_child is null then raise exception 'fixture did not create the legacy early child'; end if;
 perform public.create_restaurant_food_order_delivery_request(
  '20000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001',
  'طلب قديم','عنوان استلام المطعم',30.04,31.21,12.5,now(),'القاهرة','اختبار إصلاح الطلب القديم');
 if (select count(*) from public.service_requests where parent_request_id='40000000-0000-4000-8000-000000000001' and request_type='delivery')<>1
  then raise exception 'legacy repair created duplicate delivery child'; end if;
 if not exists(select 1 from public.delivery_request_pickup_locations
  where delivery_request_id=v_child and pickup_gps_accuracy_m=12.5 and ready_at is not null)
  then raise exception 'legacy pickup GPS/ready data was not repaired'; end if;
 if not exists(select 1 from public.delivery_handoff_details
  where request_id=v_child and dropoff_address='شارع الاختبار 1')
  then raise exception 'legacy customer handoff was not copied'; end if;
 if not exists(select 1 from public.delivery_route_details
  where delivery_request_id=v_child and trip_type='in_city')
  then raise exception 'legacy route was not repaired'; end if;
 if not exists(select 1 from public.restaurant_external_delivery_dispatch
  where delivery_request_id=v_child and delivery_organization_id='30000000-0000-4000-8000-000000000001')
  then raise exception 'legacy child was not enqueued to delivery partner'; end if;
 -- Retry must reuse the same child and not duplicate partner dispatch.
 if public.create_restaurant_food_order_delivery_request(
  '20000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001',
  'طلب قديم','عنوان استلام المطعم',30.04,31.21,12.5,now(),'القاهرة','إعادة محاولة')<>v_child
  then raise exception 'retry returned a different child request'; end if;
 select count(*) into v_count from public.restaurant_external_delivery_dispatch where delivery_request_id=v_child;
 if v_count<>1 then raise exception 'retry duplicated partner dispatch'; end if;
end $$;
-- The legacy-repair sample is complete for its own assertions; keep it outside
-- the later dispatch runtime so only the new ready order competes for test couriers.
update public.delivery_request_pickup_locations
set ready_at=now()+interval '1 day'
where delivery_request_id=(
 select id from public.service_requests
 where parent_request_id='40000000-0000-4000-8000-000000000001'
  and request_type='delivery'
 limit 1
);
-- After the old trigger is removed, new food orders must not create a child until ready.
insert into public.service_requests(id,organization_id,created_by,request_type,status,title,details,city,is_public)
values('40000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001',
 '90000000-0000-4000-8000-000000000002','food_order','in_progress','New food order','Meal','القاهرة',false);
insert into public.offers(request_id,provider_organization_id,status)
values('40000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000001','accepted');
insert into public.delivery_handoff_details(request_id,contact_name,contact_phone,dropoff_address,
 dropoff_latitude,dropoff_longitude,dropoff_city)
values('40000000-0000-4000-8000-000000000002','Customer','01000000000','شارع جديد 2',30.06,31.22,'القاهرة');
do $$
declare v_child uuid;
begin
 if exists(select 1 from public.service_requests where parent_request_id='40000000-0000-4000-8000-000000000002' and request_type='delivery')
  then raise exception 'new food order created a delivery child before ready'; end if;
 v_child:=public.create_restaurant_food_order_delivery_request(
  '20000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000002',
  'طلب جديد','عنوان مطعم جديد',30.04,31.21,10,now(),'القاهرة','إنشاء بعد الجاهزية');
 if not exists(select 1 from public.delivery_request_pickup_locations where delivery_request_id=v_child)
  or not exists(select 1 from public.delivery_handoff_details where request_id=v_child)
  or not exists(select 1 from public.delivery_route_details where delivery_request_id=v_child)
  or not exists(select 1 from public.restaurant_external_delivery_dispatch where delivery_request_id=v_child)
  then raise exception 'new ready flow did not create all dispatch dependencies'; end if;
end $$;


-- Restaurant-facing status must be readable by the accepted restaurant manager
-- and must not expose customer contact or handoff coordinates.
do $$
declare
  v_status jsonb;
begin
  v_status:=public.get_restaurant_food_order_delivery_status(
    '40000000-0000-4000-8000-000000000002'
  );
  if v_status->>'state'<>'waiting_company_partner' then
    raise exception 'expected waiting_company_partner, got %',v_status->>'state';
  end if;
  if jsonb_typeof(v_status->'company_partners')<>'array'
     or jsonb_array_length(v_status->'company_partners')<1 then
    raise exception 'restaurant status did not include its partner queue';
  end if;
  if v_status ? 'contact_phone'
     or v_status ? 'dropoff_address'
     or v_status ? 'dropoff_latitude'
     or v_status ? 'pickup_address'
     or v_status ? 'pickup_latitude' then
    raise exception 'restaurant status leaked private handoff data';
  end if;
end $$;

-- A user without restaurant manager membership must not read the status endpoint.
do $$
begin
  perform set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000003',false);
  begin
    perform public.get_restaurant_food_order_delivery_status(
      '40000000-0000-4000-8000-000000000002'
    );
    raise exception 'unauthorized user unexpectedly read restaurant delivery status';
  exception
    when insufficient_privilege then
      null;
  end;
end $$;


-- Restaurant-ready dispatch entry points must exist with restricted execution.
do $$
begin
  if to_regprocedure('public.dispatch_waiting_restaurant_food_orders()') is null then
    raise exception 'restaurant-ready dispatch worker RPC is missing';
  end if;
  if to_regprocedure('private.dispatch_ready_restaurant_food_order(uuid)') is null then
    raise exception 'private restaurant-ready dispatch helper is missing';
  end if;
  if to_regprocedure('public.dispatch_next_platform_courier(uuid,boolean)') is null then
    raise exception 'restaurant-aware platform courier dispatcher overload is missing';
  end if;
  if has_function_privilege('anon','public.dispatch_waiting_restaurant_food_orders()','EXECUTE') then
    raise exception 'anonymous users must not run restaurant dispatch';
  end if;
  if not has_function_privilege('authenticated','public.dispatch_waiting_restaurant_food_orders()','EXECUTE') then
    raise exception 'authenticated courier clients must be able to request dispatch advancement';
  end if;
  if has_function_privilege('authenticated','private.dispatch_ready_restaurant_food_order(uuid)','EXECUTE') then
    raise exception 'private dispatch helper must not be callable directly by authenticated users';
  end if;
  if not has_function_privilege('service_role','private.dispatch_ready_restaurant_food_order(uuid)','EXECUTE') then
    raise exception 'service role must be able to run the private dispatch helper';
  end if;
  if has_function_privilege('authenticated','public.dispatch_next_platform_courier(uuid,boolean)','EXECUTE') then
    raise exception 'internal restaurant-aware dispatcher overload must not be public';
  end if;
end $$;


-- Exercise the real restaurant-ready dispatcher against a disposable courier pool.
select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000001',false);
insert into auth.users(id) values
 ('90000000-0000-4000-8000-000000000004'),
 ('90000000-0000-4000-8000-000000000005')
on conflict do nothing;

do $$
declare
 v_delivery uuid;
 v_assignment uuid;
 v_first_courier uuid;
 v_second_courier uuid;
 v_attempts integer;
 v_result jsonb;
 v_debug jsonb;
begin
 select id into v_delivery from public.service_requests
 where parent_request_id='40000000-0000-4000-8000-000000000002'
  and request_type='delivery';
 if v_delivery is null then raise exception 'ready restaurant delivery child missing for dispatch runtime test'; end if;

 -- No available Maaref courier: do not fabricate an offer; activate partner SLA.
 perform public.dispatch_waiting_restaurant_food_orders();
 if not exists(select 1 from public.restaurant_ready_dispatch_sla_calls where delivery_request_id=v_delivery) then
  raise exception 'no-courier result did not activate the company partner SLA';
 end if;
 if exists(select 1 from public.platform_delivery_assignments where delivery_request_id=v_delivery) then
  raise exception 'dispatcher created a courier assignment without an eligible courier';
 end if;

 insert into public.platform_courier_profiles(user_id,display_name,approval_status,service_areas)
 values
  ('90000000-0000-4000-8000-000000000004','Courier One','approved',array['القاهرة']),
  ('90000000-0000-4000-8000-000000000005','Courier Two','approved',array['القاهرة']);

 insert into public.platform_courier_presence(user_id,is_available,location_permission,last_seen_at,current_city,current_latitude,current_longitude)
 values
  ('90000000-0000-4000-8000-000000000004',true,'granted',now(), 'القاهرة',30.04,31.21),
  ('90000000-0000-4000-8000-000000000005',true,'granted',now()-interval '1 second', 'القاهرة',30.04,31.21);

 -- First eligible courier receives exactly one 45-second offer.
 perform public.dispatch_waiting_restaurant_food_orders();
 select id,courier_user_id into v_assignment,v_first_courier
 from public.platform_delivery_assignments where delivery_request_id=v_delivery;
 if v_assignment is null or v_first_courier is null then
  raise exception 'ready restaurant order was not offered to an eligible Maaref courier';
 end if;
 select count(*) into v_attempts from public.platform_delivery_dispatch_attempts
 where delivery_request_id=v_delivery;
 if v_attempts<>1 then raise exception 'expected one first courier attempt, got %',v_attempts; end if;

 -- Repeated heartbeat while the 45-second offer is live must not create a second offer.
 perform public.dispatch_waiting_restaurant_food_orders();
 select count(*) into v_attempts from public.platform_delivery_dispatch_attempts
 where delivery_request_id=v_delivery;
 if v_attempts<>1 then raise exception 'active 45-second offer was duplicated'; end if;

 -- Expiry advances the same assignment to a different eligible courier.
 update public.platform_delivery_dispatch_attempts
 set expires_at=now()-interval '1 second'
 where delivery_request_id=v_delivery and outcome='offered';
 select coalesce(jsonb_agg(jsonb_build_object(
   'user_id',p.user_id,
   'approved',p.approval_status='approved',
   'available',pr.is_available,
   'permission',pr.location_permission,
   'recent',pr.last_seen_at>now()-interval '3 minutes',
   'coords',pr.current_latitude is not null and pr.current_longitude is not null,
   'scheduled',public.is_platform_courier_scheduled_now(p.user_id),
   'area_match',exists(select 1 from unnest(p.service_areas) area
     where private.normalize_maaref_city(area)=private.normalize_maaref_city('القاهرة')),
   'already_attempted',exists(select 1 from public.platform_delivery_dispatch_attempts x
     where x.delivery_request_id=v_delivery and x.courier_user_id=p.user_id),
   'pending_offer',exists(select 1 from public.platform_delivery_assignments a
     where a.courier_user_id=p.user_id and a.status='offered'),
   'active_tasks',(select count(*) from public.platform_delivery_assignments a
     where a.courier_user_id=p.user_id and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))
  )), '[]'::jsonb)
 into v_debug
 from public.platform_courier_profiles p
 left join public.platform_courier_presence pr on pr.user_id=p.user_id;
 raise notice 'restaurant dispatch courier candidate audit: %',v_debug;
 v_result:=private.dispatch_ready_restaurant_food_order(v_delivery);
 select courier_user_id into v_second_courier
 from public.platform_delivery_assignments where id=v_assignment;
 if v_second_courier is null or v_second_courier=v_first_courier then
  raise exception 'expired offer did not advance; first %, second %, dispatch %, candidates %',v_first_courier,v_second_courier,v_result,v_debug;
 end if;
 select count(*) into v_attempts from public.platform_delivery_dispatch_attempts
 where delivery_request_id=v_delivery;
 if v_attempts<>2 then raise exception 'expected exactly two sequential courier attempts, got %',v_attempts; end if;

 -- A courier decline advances immediately and does not leave an active offer behind.
 perform set_config('request.jwt.claim.sub',v_second_courier::text,false);
 v_result:=public.respond_to_platform_delivery_offer(v_assignment,'declined');
 if v_result->>'state'<>'declined' then
  raise exception 'courier decline was not accepted: %',v_result;
 end if;
 if exists(select 1 from public.platform_delivery_assignments
   where delivery_request_id=v_delivery and status='offered') then
  raise exception 'declined courier left an active offer';
 end if;
 if (select count(*) from public.platform_delivery_assignments where delivery_request_id=v_delivery)<>1 then
  raise exception 'one delivery request must keep one serialized platform assignment row';
 end if;
 if exists(select 1 from public.delivery_courier_assignments
   where delivery_request_id=v_delivery
    and status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')) then
  raise exception 'company and Maaref-direct couriers received the same request concurrently';
 end if;
 if exists(select 1 from public.restaurant_external_delivery_dispatch
   where delivery_request_id=v_delivery and status='accepted') then
  raise exception 'company partner accepted while courier fallback was still active';
 end if;
 if not exists(select 1 from public.restaurant_ready_dispatch_sla_calls where delivery_request_id=v_delivery) then
  raise exception 'final courier exhaustion did not re-activate company partner SLA';
 end if;
end $$;
