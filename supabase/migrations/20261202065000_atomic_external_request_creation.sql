-- Create restaurant external delivery request, handoff, pickup and route atomically.
drop function if exists public.create_external_delivery_request(
 uuid,text,text,text,double precision,double precision,timestamptz,text,text,text,double precision,double precision,text
);

create or replace function public.create_external_delivery_request(
 p_restaurant_organization_id uuid,p_title text,p_city text,
 p_pickup_address text,p_pickup_latitude double precision,p_pickup_longitude double precision,
 p_ready_at timestamptz,p_contact_name text,p_contact_phone text,
 p_dropoff_address text,p_dropoff_latitude double precision,p_dropoff_longitude double precision,
 p_notes text default null,p_dropoff_city text default null
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_request_id uuid; v_trip_type text;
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
  or p_pickup_latitude not between -90 and 90 or p_pickup_longitude not between -180 and 180
  or p_dropoff_latitude not between -90 and 90 or p_dropoff_longitude not between -180 and 180 then
  raise exception 'Complete and valid pickup and delivery details are required';
 end if;
 v_trip_type:=case when lower(trim(p_city))=lower(trim(p_dropoff_city)) then 'in_city' else 'intercity' end;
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
 insert into public.delivery_route_details(delivery_request_id,created_by,trip_type,pickup_address,pickup_latitude,pickup_longitude,dropoff_address,dropoff_latitude,dropoff_longitude,dropoff_city)
 values(v_request_id,(select auth.uid()),v_trip_type,trim(p_pickup_address),p_pickup_latitude,p_pickup_longitude,trim(p_dropoff_address),p_dropoff_latitude,p_dropoff_longitude,trim(p_dropoff_city));
 return v_request_id;
end; $$;