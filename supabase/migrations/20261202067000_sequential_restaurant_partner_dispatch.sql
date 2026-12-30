-- Enforce restaurant partner priority: only the first eligible company receives the request; rejection advances to the next.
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
  and not exists(select 1 from public.restaurant_external_delivery_dispatch accepted
    where accepted.delivery_request_id=d.delivery_request_id and accepted.status='accepted')
  and not exists(
    select 1 from public.restaurant_external_delivery_dispatch prev
    join public.delivery_coverage_areas pc on pc.organization_id=prev.delivery_organization_id
      and pc.is_active and lower(trim(pc.city))=lower(trim(r.city))
    where prev.delivery_request_id=d.delivery_request_id and prev.status='pending'
      and (prev.partner_priority<d.partner_priority
        or (prev.partner_priority=d.partner_priority and (prev.created_at<d.created_at
          or (prev.created_at=d.created_at and prev.id<d.id))))
      and (rd.trip_type<>'intercity' or exists(select 1 from public.delivery_coverage_areas pd
        where pd.organization_id=prev.delivery_organization_id and pd.is_active
          and lower(trim(pd.city))=lower(trim(rd.dropoff_city))))
  )
 order by d.partner_priority,d.created_at,d.id limit 100;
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
 return query
 select d.delivery_organization_id,o.name,d.partner_priority,
  case
   when d.status='pending' and not exists(select 1 from public.delivery_coverage_areas ca
     where ca.organization_id=d.delivery_organization_id and ca.is_active and lower(trim(ca.city))=lower(trim(v_city)))
    then 'no_coverage'
   when d.status='pending' and v_trip_type='intercity' and not exists(select 1 from public.delivery_coverage_areas ca
     where ca.organization_id=d.delivery_organization_id and ca.is_active and lower(trim(ca.city))=lower(trim(v_dropoff_city)))
    then 'no_coverage'
   when d.status='pending' and exists(
    select 1 from public.restaurant_external_delivery_dispatch prev
    join public.delivery_coverage_areas pc on pc.organization_id=prev.delivery_organization_id
     and pc.is_active and lower(trim(pc.city))=lower(trim(v_city))
    where prev.delivery_request_id=d.delivery_request_id and prev.status='pending'
     and (prev.partner_priority<d.partner_priority or
       (prev.partner_priority=d.partner_priority and (prev.created_at<d.created_at or (prev.created_at=d.created_at and prev.id<d.id))))
     and (v_trip_type<>'intercity' or exists(select 1 from public.delivery_coverage_areas pd
       where pd.organization_id=prev.delivery_organization_id and pd.is_active and lower(trim(pd.city))=lower(trim(v_dropoff_city))))
   ) then 'waiting_turn'
   else d.status
  end,
  d.responded_at,d.response_notes
 from public.restaurant_external_delivery_dispatch d join public.organizations o on o.id=d.delivery_organization_id
 where d.delivery_request_id=p_delivery_request_id order by d.partner_priority,d.created_at,d.id;
end; $$;