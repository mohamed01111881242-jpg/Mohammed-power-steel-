-- Track destination city and require coverage for both ends of intercity routes.
alter table public.delivery_route_details add column if not exists dropoff_city text;

create or replace function public.save_external_delivery_route_details(
 p_delivery_request_id uuid,p_dropoff_city text
) returns text
language plpgsql security definer set search_path=''
as $$
declare v_restaurant uuid; v_pickup public.delivery_request_pickup_locations%rowtype;
 v_handoff public.delivery_handoff_details%rowtype; v_city text; v_trip_type text;
begin
 select organization_id,city into v_restaurant,v_city from public.service_requests
 where id=p_delivery_request_id and request_type='delivery' and title like 'طلب توصيل خارجي:%' for update;
 if v_restaurant is null or not private.has_org_role(v_restaurant,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 if nullif(trim(p_dropoff_city),'') is null then raise exception 'Destination city is required'; end if;
 select * into v_pickup from public.delivery_request_pickup_locations where delivery_request_id=p_delivery_request_id;
 select * into v_handoff from public.delivery_handoff_details where request_id=p_delivery_request_id;
 if v_pickup.delivery_request_id is null or v_handoff.request_id is null then raise exception 'Pickup and delivery details are incomplete'; end if;
 v_trip_type:=case when lower(trim(v_city))=lower(trim(p_dropoff_city)) then 'in_city' else 'intercity' end;
 insert into public.delivery_route_details(
  delivery_request_id,created_by,trip_type,pickup_address,pickup_latitude,pickup_longitude,
  dropoff_address,dropoff_latitude,dropoff_longitude,dropoff_city
 ) values(
  p_delivery_request_id,(select auth.uid()),v_trip_type,v_pickup.pickup_address,
  v_pickup.pickup_latitude,v_pickup.pickup_longitude,v_handoff.dropoff_address,
  v_handoff.dropoff_latitude,v_handoff.dropoff_longitude,trim(p_dropoff_city)
 )
 on conflict(delivery_request_id) do update set trip_type=excluded.trip_type,
  pickup_address=excluded.pickup_address,pickup_latitude=excluded.pickup_latitude,
  pickup_longitude=excluded.pickup_longitude,dropoff_address=excluded.dropoff_address,
  dropoff_latitude=excluded.dropoff_latitude,dropoff_longitude=excluded.dropoff_longitude,
  dropoff_city=excluded.dropoff_city,updated_at=now();
 return v_trip_type;
end; $$;

create or replace function public.list_external_delivery_partner_requests(p_organization_id uuid)
returns table(delivery_request_id uuid,dispatch_id uuid,restaurant_organization_id uuid,restaurant_name text,request_title text,request_city text,request_details text,pickup_address text,pickup_latitude double precision,pickup_longitude double precision,dropoff_address text,dropoff_latitude double precision,dropoff_longitude double precision,ready_at timestamptz,partner_priority integer,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager'])
  or not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company') then
  raise exception 'Delivery company manager access required' using errcode='42501';
 end if;
 return query
 select d.delivery_request_id,d.id,d.restaurant_organization_id,rorg.name,r.title,r.city,r.details,
  pl.pickup_address,pl.pickup_latitude,pl.pickup_longitude,h.dropoff_address,h.dropoff_latitude,h.dropoff_longitude,
  pl.ready_at,d.partner_priority,d.created_at
 from public.restaurant_external_delivery_dispatch d
 join public.service_requests r on r.id=d.delivery_request_id and r.status not in ('cancelled','completed')
 join public.organizations rorg on rorg.id=d.restaurant_organization_id
 join public.delivery_request_pickup_locations pl on pl.delivery_request_id=d.delivery_request_id
 join public.delivery_handoff_details h on h.request_id=d.delivery_request_id
 join public.delivery_route_details rd on rd.delivery_request_id=d.delivery_request_id
 where d.delivery_organization_id=p_organization_id and d.status='pending'
  and exists(select 1 from public.delivery_coverage_areas ca where ca.organization_id=p_organization_id
    and ca.is_active and lower(trim(ca.city))=lower(trim(r.city)))
  and (rd.trip_type<>'intercity' or exists(select 1 from public.delivery_coverage_areas ca
    where ca.organization_id=p_organization_id and ca.is_active and lower(trim(ca.city))=lower(trim(rd.dropoff_city))))
  and not exists(select 1 from public.restaurant_external_delivery_dispatch x
    where x.delivery_request_id=d.delivery_request_id and x.status='accepted')
 order by d.partner_priority,d.created_at limit 100;
end; $$;

create or replace function public.list_restaurant_external_delivery_status(p_delivery_request_id uuid)
returns table(delivery_organization_id uuid,company_name text,partner_priority integer,status text,responded_at timestamptz,response_notes text)
language plpgsql stable security definer set search_path=''
as $$
declare v_restaurant uuid; v_city text; v_dropoff_city text; v_trip_type text;
begin
 select r.organization_id,r.city,rd.dropoff_city,rd.trip_type into v_restaurant,v_city,v_dropoff_city,v_trip_type
 from public.service_requests r left join public.delivery_route_details rd on rd.delivery_request_id=r.id
 where r.id=p_delivery_request_id and r.request_type='delivery';
 if v_restaurant is null or not private.has_org_role(v_restaurant,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 return query select d.delivery_organization_id,o.name,d.partner_priority,
  case when d.status='pending' and (
    not exists(select 1 from public.delivery_coverage_areas ca where ca.organization_id=d.delivery_organization_id
      and ca.is_active and lower(trim(ca.city))=lower(trim(v_city)))
    or (v_trip_type='intercity' and not exists(select 1 from public.delivery_coverage_areas ca
      where ca.organization_id=d.delivery_organization_id and ca.is_active and lower(trim(ca.city))=lower(trim(v_dropoff_city))))
  ) then 'no_coverage' else d.status end,
  d.responded_at,d.response_notes
 from public.restaurant_external_delivery_dispatch d join public.organizations o on o.id=d.delivery_organization_id
 where d.delivery_request_id=p_delivery_request_id order by d.partner_priority;
end; $$;