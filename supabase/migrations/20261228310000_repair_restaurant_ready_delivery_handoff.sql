-- Repair both newly-created and legacy early-created restaurant delivery children.
-- The caller must be an authorized restaurant manager and the food order must be accepted.
-- The parent row lock serializes concurrent "ready" retries for the same food order.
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
 p_notes text default null::text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
 v_order public.service_requests%rowtype;
 v_handoff public.delivery_handoff_details%rowtype;
 v_delivery_request_id uuid;
 v_restaurant_city text;
 v_trip_type text;
begin
 if (select auth.uid()) is null
  or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
  or not exists(select 1 from public.organizations o
    where o.id=p_restaurant_organization_id and o.account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;

 select * into v_order
 from public.service_requests r
 where r.id=p_food_order_request_id
  and r.request_type='food_order'
  and r.status='in_progress'
 for update;

 if v_order.id is null or not exists(
  select 1 from public.offers o
  where o.request_id=v_order.id
   and o.provider_organization_id=p_restaurant_organization_id
   and o.status='accepted'
 ) then
  raise exception 'Accepted food order for this restaurant was not found' using errcode='42501';
 end if;

 select * into v_handoff
 from public.delivery_handoff_details h
 where h.request_id=v_order.id;

 if v_handoff.request_id is null then
  raise exception 'Customer delivery details are not available for this order';
 end if;

 select o.city into v_restaurant_city
 from public.organizations o where o.id=p_restaurant_organization_id;

 if nullif(trim(p_title),'') is null
  or nullif(trim(p_pickup_address),'') is null
  or nullif(trim(p_dropoff_city),'') is null
  or nullif(trim(v_restaurant_city),'') is null
  or p_pickup_latitude is null or p_pickup_latitude not between -90 and 90
  or p_pickup_longitude is null or p_pickup_longitude not between -180 and 180
  or p_pickup_accuracy_m is null or p_pickup_accuracy_m<0 or p_pickup_accuracy_m>100
  or p_ready_at is null then
  raise exception 'Complete pickup address, accurate GPS (100m or better), ready time and delivery city are required';
 end if;

 v_trip_type:=case
  when lower(trim(v_restaurant_city))=lower(trim(p_dropoff_city)) then 'in_city'
  else 'intercity'
 end;

 -- Reuse the legacy child if one exists; never delete or replace offers/assignments.
 select r.id into v_delivery_request_id
 from public.service_requests r
 where r.request_type='delivery' and r.parent_request_id=v_order.id
 for update;

 if v_delivery_request_id is null then
  insert into public.service_requests(
   organization_id,created_by,request_type,title,details,city,status,is_public,parent_request_id
  ) values(
   p_restaurant_organization_id,(select auth.uid()),'delivery',
   'طلب توصيل خارجي: '||left(trim(p_title),150),
   coalesce(nullif(trim(p_notes),''),'طلب توصيل مرتبط بطلب طعام مقبول داخل معارف.'),
   trim(v_restaurant_city),'open',false,v_order.id
  )
  returning id into v_delivery_request_id;
 else
  if exists(select 1 from public.service_requests r
    where r.id=v_delivery_request_id and r.status in ('cancelled','completed')) then
   raise exception 'The linked delivery request is already closed and cannot be reactivated';
  end if;
  update public.service_requests
  set title='طلب توصيل خارجي: '||left(trim(p_title),150),
   details=coalesce(nullif(trim(p_notes),''),details),
   city=trim(v_restaurant_city)
  where id=v_delivery_request_id
   and status not in ('cancelled','completed');
 end if;

 -- Upsert all dispatch-critical data for both legacy and new child requests.
 insert into public.delivery_request_pickup_locations(
  delivery_request_id,restaurant_organization_id,pickup_address,
  pickup_latitude,pickup_longitude,pickup_gps_accuracy_m,ready_at
 ) values(
  v_delivery_request_id,p_restaurant_organization_id,trim(p_pickup_address),
  p_pickup_latitude,p_pickup_longitude,p_pickup_accuracy_m,p_ready_at
 )
 on conflict(delivery_request_id) do update set
  restaurant_organization_id=excluded.restaurant_organization_id,
  pickup_address=excluded.pickup_address,
  pickup_latitude=excluded.pickup_latitude,
  pickup_longitude=excluded.pickup_longitude,
  pickup_gps_accuracy_m=excluded.pickup_gps_accuracy_m,
  ready_at=excluded.ready_at;

 insert into public.delivery_handoff_details(
  request_id,contact_name,contact_phone,dropoff_address,
  dropoff_latitude,dropoff_longitude,dropoff_city,updated_at
 ) values(
  v_delivery_request_id,v_handoff.contact_name,v_handoff.contact_phone,
  v_handoff.dropoff_address,v_handoff.dropoff_latitude,
  v_handoff.dropoff_longitude,v_handoff.dropoff_city,now()
 )
 on conflict(request_id) do update set
  contact_name=excluded.contact_name,
  contact_phone=excluded.contact_phone,
  dropoff_address=excluded.dropoff_address,
  dropoff_latitude=excluded.dropoff_latitude,
  dropoff_longitude=excluded.dropoff_longitude,
  dropoff_city=excluded.dropoff_city,
  updated_at=now();

 insert into public.delivery_route_details(
  delivery_request_id,created_by,trip_type,pickup_address,
  pickup_latitude,pickup_longitude,dropoff_address,
  dropoff_latitude,dropoff_longitude,dropoff_city
 ) values(
  v_delivery_request_id,(select auth.uid()),v_trip_type,trim(p_pickup_address),
  p_pickup_latitude,p_pickup_longitude,v_handoff.dropoff_address,
  v_handoff.dropoff_latitude,v_handoff.dropoff_longitude,trim(p_dropoff_city)
 )
 on conflict(delivery_request_id) do update set
  trip_type=excluded.trip_type,
  pickup_address=excluded.pickup_address,
  pickup_latitude=excluded.pickup_latitude,
  pickup_longitude=excluded.pickup_longitude,
  dropoff_address=excluded.dropoff_address,
  dropoff_latitude=excluded.dropoff_latitude,
  dropoff_longitude=excluded.dropoff_longitude,
  dropoff_city=excluded.dropoff_city,
  updated_at=now();

 -- New requests are also covered by the AFTER INSERT enqueue trigger.
 -- This explicit idempotent insert repairs legacy children created before readiness.
 insert into public.restaurant_external_delivery_dispatch(
  delivery_request_id,restaurant_organization_id,delivery_organization_id,partner_priority
 )
 select v_delivery_request_id,p.restaurant_organization_id,p.delivery_organization_id,p.priority
 from public.restaurant_delivery_partners p
 join public.organizations d on d.id=p.delivery_organization_id
  and d.account_type='delivery_company' and d.is_listed=true
 where p.restaurant_organization_id=p_restaurant_organization_id
  and p.is_active=true
 on conflict(delivery_request_id,delivery_organization_id) do nothing;

 return v_delivery_request_id;
end;
$function$;

revoke all on function private.create_restaurant_food_order_delivery_request(
 uuid,uuid,text,text,double precision,double precision,double precision,timestamptz,text,text
) from public,anon;
grant execute on function private.create_restaurant_food_order_delivery_request(
 uuid,uuid,text,text,double precision,double precision,double precision,timestamptz,text,text
) to authenticated;

create or replace function public.create_restaurant_food_order_delivery_request(
 p_restaurant_organization_id uuid,
 p_food_order_request_id uuid,
 p_title text,
 p_pickup_address text,
 p_pickup_latitude double precision,
 p_pickup_longitude double precision,
 p_pickup_accuracy_m double precision,
 p_ready_at timestamptz,
 p_dropoff_city text,
 p_notes text default null::text
)
returns uuid
language sql
security invoker
set search_path = ''
as $function$
 select private.create_restaurant_food_order_delivery_request(
  p_restaurant_organization_id,p_food_order_request_id,p_title,p_pickup_address,
  p_pickup_latitude,p_pickup_longitude,p_pickup_accuracy_m,p_ready_at,p_dropoff_city,p_notes
 );
$function$;

revoke all on function public.create_restaurant_food_order_delivery_request(
 uuid,uuid,text,text,double precision,double precision,double precision,timestamptz,text,text
) from public,anon;
grant execute on function public.create_restaurant_food_order_delivery_request(
 uuid,uuid,text,text,double precision,double precision,double precision,timestamptz,text,text
) to authenticated;
