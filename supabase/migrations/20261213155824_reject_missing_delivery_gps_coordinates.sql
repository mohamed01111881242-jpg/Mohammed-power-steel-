create or replace function public.save_customer_parcel_route(
 p_delivery_request_id uuid,p_trip_type text,
 p_pickup_address text,p_pickup_latitude double precision,p_pickup_longitude double precision,
 p_dropoff_address text,p_dropoff_latitude double precision,p_dropoff_longitude double precision
)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare v_user uuid := auth.uid();
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_trip_type not in ('in_city','intercity')
  or nullif(trim(p_pickup_address),'') is null
  or nullif(trim(p_dropoff_address),'') is null
  or p_pickup_latitude is null or p_pickup_longitude is null
  or p_dropoff_latitude is null or p_dropoff_longitude is null
  or p_pickup_latitude not between -90 and 90
  or p_pickup_longitude not between -180 and 180
  or p_dropoff_latitude not between -90 and 90
  or p_dropoff_longitude not between -180 and 180 then
  raise exception 'Pickup, dropoff and valid map coordinates are required';
 end if;
 if not exists(select 1 from public.service_requests r
  where r.id=p_delivery_request_id and r.created_by=v_user and r.request_type='delivery') then
  raise exception 'Only the customer who created this delivery request can save its route' using errcode='42501';
 end if;
 if exists(select 1 from public.delivery_courier_assignments a
  where a.delivery_request_id=p_delivery_request_id
   and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered')) then
  raise exception 'Route details cannot be changed after courier assignment';
 end if;
 insert into public.delivery_route_details(
  delivery_request_id,created_by,trip_type,pickup_address,pickup_latitude,pickup_longitude,
  dropoff_address,dropoff_latitude,dropoff_longitude
 ) values(
  p_delivery_request_id,v_user,p_trip_type,trim(p_pickup_address),p_pickup_latitude,p_pickup_longitude,
  trim(p_dropoff_address),p_dropoff_latitude,p_dropoff_longitude
 )
 on conflict(delivery_request_id) do update set
  trip_type=excluded.trip_type,pickup_address=excluded.pickup_address,
  pickup_latitude=excluded.pickup_latitude,pickup_longitude=excluded.pickup_longitude,
  dropoff_address=excluded.dropoff_address,dropoff_latitude=excluded.dropoff_latitude,
  dropoff_longitude=excluded.dropoff_longitude,road_distance_meters=null,
  road_duration_seconds=null,route_geometry=null,route_provider=null,
  quoted_delivery_fee_egp=null,pricing_rule_id=null,quote_created_at=null,
  quote_expires_at=null,updated_at=now();
end;
$function$;

create or replace function public.create_external_delivery_request(
 p_restaurant_organization_id uuid,p_title text,p_city text,
 p_pickup_address text,p_pickup_latitude double precision,p_pickup_longitude double precision,
 p_ready_at timestamptz,p_contact_name text,p_contact_phone text,
 p_dropoff_address text,p_dropoff_latitude double precision,p_dropoff_longitude double precision,
 p_notes text default null,p_dropoff_city text default null
)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare v_request_id uuid;v_trip_type text;
begin
 if (select auth.uid()) is null
  or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
  or not exists(select 1 from public.organizations o where o.id=p_restaurant_organization_id and o.account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 if nullif(trim(p_title),'') is null or nullif(trim(p_city),'') is null
  or nullif(trim(p_dropoff_city),'') is null or nullif(trim(p_pickup_address),'') is null
  or nullif(trim(p_contact_name),'') is null or nullif(trim(p_contact_phone),'') is null
  or nullif(trim(p_dropoff_address),'') is null
  or p_pickup_latitude is null or p_pickup_longitude is null
  or p_dropoff_latitude is null or p_dropoff_longitude is null
  or p_pickup_latitude not between -90 and 90 or p_pickup_longitude not between -180 and 180
  or p_dropoff_latitude not between -90 and 90 or p_dropoff_longitude not between -180 and 180 then
  raise exception 'Complete and valid pickup and delivery details are required';
 end if;
 v_trip_type:=case when lower(trim(p_city))=lower(trim(p_dropoff_city)) then 'in_city' else 'intercity' end;
 insert into public.service_requests(organization_id,created_by,request_type,title,details,city,status,is_public)
 values(p_restaurant_organization_id,(select auth.uid()),'delivery',
  'طلب توصيل خارجي: '||left(trim(p_title),150),
  coalesce(nullif(trim(p_notes),''),'طلب توصيل خارجي أدخله المطعم.'),trim(p_city),'open',false)
 returning id into v_request_id;
 insert into public.delivery_handoff_details(request_id,contact_name,contact_phone,dropoff_address,dropoff_latitude,dropoff_longitude)
 values(v_request_id,trim(p_contact_name),trim(p_contact_phone),trim(p_dropoff_address),p_dropoff_latitude,p_dropoff_longitude);
 insert into public.delivery_request_pickup_locations(delivery_request_id,restaurant_organization_id,pickup_address,pickup_latitude,pickup_longitude,ready_at)
 values(v_request_id,p_restaurant_organization_id,trim(p_pickup_address),p_pickup_latitude,p_pickup_longitude,p_ready_at);
 insert into public.delivery_route_details(delivery_request_id,created_by,trip_type,pickup_address,pickup_latitude,pickup_longitude,dropoff_address,dropoff_latitude,dropoff_longitude,dropoff_city)
 values(v_request_id,(select auth.uid()),v_trip_type,trim(p_pickup_address),p_pickup_latitude,p_pickup_longitude,trim(p_dropoff_address),p_dropoff_latitude,p_dropoff_longitude,trim(p_dropoff_city));
 return v_request_id;
end;
$function$;