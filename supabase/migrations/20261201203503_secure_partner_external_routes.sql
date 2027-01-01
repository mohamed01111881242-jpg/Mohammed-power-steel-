-- Keep restaurant-originated external deliveries private to their active partner companies.
create or replace function public.create_external_delivery_request(
 p_restaurant_organization_id uuid,p_title text,p_city text,
 p_pickup_address text,p_pickup_latitude double precision,p_pickup_longitude double precision,
 p_ready_at timestamptz,p_contact_name text,p_contact_phone text,
 p_dropoff_address text,p_dropoff_latitude double precision,p_dropoff_longitude double precision,
 p_notes text default null
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_request_id uuid;
begin
 if (select auth.uid()) is null
   or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
   or not exists(select 1 from public.organizations o where o.id=p_restaurant_organization_id and o.account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 if nullif(trim(p_title),'') is null or nullif(trim(p_city),'') is null
  or nullif(trim(p_pickup_address),'') is null or nullif(trim(p_contact_name),'') is null
  or nullif(trim(p_contact_phone),'') is null or nullif(trim(p_dropoff_address),'') is null
  or p_pickup_latitude not between -90 and 90 or p_pickup_longitude not between -180 and 180
  or p_dropoff_latitude not between -90 and 90 or p_dropoff_longitude not between -180 and 180 then
  raise exception 'Complete and valid pickup and delivery details are required';
 end if;
 insert into public.service_requests(organization_id,created_by,request_type,title,details,city,status,is_public)
 values(p_restaurant_organization_id,(select auth.uid()),'delivery',
  'طلب توصيل خارجي: '||left(trim(p_title),150),
  coalesce(nullif(trim(p_notes),''),'طلب توصيل خارجي أدخله المطعم.'),
  trim(p_city),'open',false)
 returning id into v_request_id;
 insert into public.delivery_handoff_details(request_id,contact_name,contact_phone,dropoff_address,dropoff_latitude,dropoff_longitude)
 values(v_request_id,trim(p_contact_name),trim(p_contact_phone),trim(p_dropoff_address),p_dropoff_latitude,p_dropoff_longitude);
 insert into public.delivery_request_pickup_locations(delivery_request_id,restaurant_organization_id,pickup_address,pickup_latitude,pickup_longitude,ready_at)
 values(v_request_id,p_restaurant_organization_id,trim(p_pickup_address),p_pickup_latitude,p_pickup_longitude,p_ready_at);
 return v_request_id;
end; $$;

create or replace function public.save_external_delivery_route_details(
 p_delivery_request_id uuid,p_dropoff_city text
) returns text
language plpgsql security definer set search_path=''
as $$
declare v_restaurant uuid; v_pickup public.delivery_request_pickup_locations%rowtype;
 v_handoff public.delivery_handoff_details%rowtype; v_city text; v_trip_type text;
begin
 select organization_id,city into v_restaurant,v_city from public.service_requests
 where id=p_delivery_request_id and request_type='delivery'
  and title like 'طلب توصيل خارجي:%' for update;
 if v_restaurant is null or not private.has_org_role(v_restaurant,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 if nullif(trim(p_dropoff_city),'') is null then raise exception 'Destination city is required'; end if;
 select * into v_pickup from public.delivery_request_pickup_locations where delivery_request_id=p_delivery_request_id;
 select * into v_handoff from public.delivery_handoff_details where request_id=p_delivery_request_id;
 if v_pickup.delivery_request_id is null or v_handoff.request_id is null then
  raise exception 'Pickup and delivery details are incomplete';
 end if;
 v_trip_type:=case when lower(trim(v_city))=lower(trim(p_dropoff_city)) then 'in_city' else 'intercity' end;
 insert into public.delivery_route_details(
  delivery_request_id,created_by,trip_type,pickup_address,pickup_latitude,pickup_longitude,
  dropoff_address,dropoff_latitude,dropoff_longitude
 ) values(
  p_delivery_request_id,(select auth.uid()),v_trip_type,v_pickup.pickup_address,
  v_pickup.pickup_latitude,v_pickup.pickup_longitude,v_handoff.dropoff_address,
  v_handoff.dropoff_latitude,v_handoff.dropoff_longitude
 )
 on conflict(delivery_request_id) do update set trip_type=excluded.trip_type,
  pickup_address=excluded.pickup_address,pickup_latitude=excluded.pickup_latitude,
  pickup_longitude=excluded.pickup_longitude,dropoff_address=excluded.dropoff_address,
  dropoff_latitude=excluded.dropoff_latitude,dropoff_longitude=excluded.dropoff_longitude,
  updated_at=now();
 return v_trip_type;
end; $$;
revoke all on function public.save_external_delivery_route_details(uuid,text) from public,anon;
grant execute on function public.save_external_delivery_route_details(uuid,text) to authenticated;