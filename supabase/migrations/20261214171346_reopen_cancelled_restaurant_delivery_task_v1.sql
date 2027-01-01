create or replace function private.create_restaurant_food_order_delivery_request(
 p_restaurant_organization_id uuid,
 p_food_order_request_id uuid,
 p_title text,
 p_pickup_address text,
 p_pickup_latitude double precision,
 p_pickup_longitude double precision,
 p_pickup_accuracy_m double precision,
 p_ready_at timestamptz,
 p_dropoff_city text,
 p_notes text default null
) returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
 v_order public.service_requests%rowtype;
 v_handoff public.delivery_handoff_details%rowtype;
 v_delivery_request_id uuid;
 v_restaurant_city text;
 v_trip_type text;
 v_dispatch jsonb;
 v_existing_status text;
begin
 if (select auth.uid()) is null
   or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
   or not exists(select 1 from public.organizations o where o.id=p_restaurant_organization_id and o.account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;

 select * into v_order from public.service_requests r
 where r.id=p_food_order_request_id and r.request_type='food_order'
   and r.targeted_provider_organization_id=p_restaurant_organization_id
   and r.status in ('open','in_progress') for update;

 if v_order.id is null
   or not exists(select 1 from public.restaurant_order_operations op
      where op.request_id=v_order.id and op.restaurant_organization_id=p_restaurant_organization_id and op.status='ready')
   or not exists(select 1 from public.restaurant_order_items i
      where i.request_id=v_order.id and i.restaurant_organization_id=p_restaurant_organization_id) then
  raise exception 'Ready food order for this restaurant was not found' using errcode='42501';
 end if;

 select * into v_handoff from public.delivery_handoff_details h where h.request_id=v_order.id;
 if v_handoff.request_id is null then raise exception 'Customer delivery details are not available for this order'; end if;

 select o.city into v_restaurant_city from public.organizations o where o.id=p_restaurant_organization_id;
 if nullif(trim(p_title),'') is null or nullif(trim(p_pickup_address),'') is null
  or nullif(trim(coalesce(v_handoff.dropoff_city,p_dropoff_city)),'') is null
  or nullif(trim(v_restaurant_city),'') is null
  or p_pickup_latitude is null or p_pickup_latitude not between -90 and 90
  or p_pickup_longitude is null or p_pickup_longitude not between -180 and 180
  or p_pickup_accuracy_m is null or p_pickup_accuracy_m<0 or p_pickup_accuracy_m>100
  or p_ready_at is null then
  raise exception 'Complete pickup address, accurate GPS (100m or better), ready time and customer delivery city are required';
 end if;

 select r.id,r.status into v_delivery_request_id,v_existing_status
 from public.service_requests r
 where r.request_type='delivery' and r.parent_request_id=v_order.id
 limit 1;

 v_trip_type:=case when private.normalize_maaref_city(v_restaurant_city)=private.normalize_maaref_city(v_handoff.dropoff_city) then 'in_city' else 'intercity' end;

 if v_delivery_request_id is not null and v_existing_status <> 'cancelled' then
  return v_delivery_request_id;
 end if;

 if v_delivery_request_id is null then
  insert into public.service_requests(organization_id,created_by,request_type,title,details,city,status,is_public,parent_request_id)
  values(p_restaurant_organization_id,(select auth.uid()),'delivery','طلب توصيل خارجي: '||left(trim(p_title),150),
   coalesce(nullif(trim(p_notes),''),'طلب توصيل مرتبط بطلب طعام جاهز داخل معارف.'),trim(v_restaurant_city),'open',false,v_order.id)
  returning id into v_delivery_request_id;
 else
  update public.service_requests
  set status='open',
      title='طلب توصيل خارجي: '||left(trim(p_title),150),
      details=coalesce(nullif(trim(p_notes),''),'إعادة فتح مهمة توصيل لطلب طعام جاهز داخل معارف.'),
      city=trim(v_restaurant_city),
      updated_at=now()
  where id=v_delivery_request_id and status='cancelled';
 end if;

 insert into public.delivery_request_pickup_locations(delivery_request_id,restaurant_organization_id,pickup_address,pickup_latitude,pickup_longitude,pickup_gps_accuracy_m,ready_at)
 values(v_delivery_request_id,p_restaurant_organization_id,trim(p_pickup_address),p_pickup_latitude,p_pickup_longitude,p_pickup_accuracy_m,p_ready_at)
 on conflict(delivery_request_id) do update set
  restaurant_organization_id=excluded.restaurant_organization_id,
  pickup_address=excluded.pickup_address,
  pickup_latitude=excluded.pickup_latitude,
  pickup_longitude=excluded.pickup_longitude,
  pickup_gps_accuracy_m=excluded.pickup_gps_accuracy_m,
  ready_at=excluded.ready_at;

 insert into public.delivery_handoff_details(request_id,contact_name,contact_phone,dropoff_address,dropoff_latitude,dropoff_longitude,dropoff_city,updated_at)
 values(v_delivery_request_id,v_handoff.contact_name,v_handoff.contact_phone,v_handoff.dropoff_address,
  v_handoff.dropoff_latitude,v_handoff.dropoff_longitude,coalesce(v_handoff.dropoff_city,p_dropoff_city),now())
 on conflict(request_id) do update set contact_name=excluded.contact_name,contact_phone=excluded.contact_phone,
  dropoff_address=excluded.dropoff_address,dropoff_latitude=excluded.dropoff_latitude,
  dropoff_longitude=excluded.dropoff_longitude,dropoff_city=excluded.dropoff_city,updated_at=now();

 insert into public.delivery_route_details(delivery_request_id,created_by,trip_type,pickup_address,pickup_latitude,pickup_longitude,
  dropoff_address,dropoff_latitude,dropoff_longitude,dropoff_city)
 values(v_delivery_request_id,(select auth.uid()),v_trip_type,trim(p_pickup_address),p_pickup_latitude,p_pickup_longitude,
  v_handoff.dropoff_address,v_handoff.dropoff_latitude,v_handoff.dropoff_longitude,coalesce(v_handoff.dropoff_city,p_dropoff_city))
 on conflict(delivery_request_id) do update set
  trip_type=excluded.trip_type,pickup_address=excluded.pickup_address,
  pickup_latitude=excluded.pickup_latitude,pickup_longitude=excluded.pickup_longitude,
  dropoff_address=excluded.dropoff_address,dropoff_latitude=excluded.dropoff_latitude,
  dropoff_longitude=excluded.dropoff_longitude,dropoff_city=excluded.dropoff_city;

 v_dispatch:=private.dispatch_ready_restaurant_food_order(v_delivery_request_id);
 return v_delivery_request_id;
end;
$function$;