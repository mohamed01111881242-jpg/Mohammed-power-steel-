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
