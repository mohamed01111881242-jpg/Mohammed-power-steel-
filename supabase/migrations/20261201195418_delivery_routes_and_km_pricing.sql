-- Maaref unified delivery route data and per-kilometer pricing foundation.
-- Additive only. Do not apply until the existing migration history and prerequisites are verified.

create table if not exists public.delivery_route_details (
  delivery_request_id uuid primary key references public.service_requests(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete restrict,
  trip_type text not null check (trip_type in ('in_city','intercity')),
  pickup_address text not null check (length(trim(pickup_address)) between 3 and 500),
  pickup_latitude double precision not null check (pickup_latitude between -90 and 90),
  pickup_longitude double precision not null check (pickup_longitude between -180 and 180),
  dropoff_address text not null check (length(trim(dropoff_address)) between 3 and 500),
  dropoff_latitude double precision not null check (dropoff_latitude between -90 and 90),
  dropoff_longitude double precision not null check (dropoff_longitude between -180 and 180),
  road_distance_meters bigint check (road_distance_meters is null or road_distance_meters > 0),
  road_duration_seconds integer check (road_duration_seconds is null or road_duration_seconds > 0),
  route_geometry jsonb,
  route_provider text,
  quoted_delivery_fee_egp numeric(12,2) check (quoted_delivery_fee_egp is null or quoted_delivery_fee_egp >= 0),
  pricing_rule_id uuid,
  quote_created_at timestamptz,
  quote_expires_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists delivery_route_details_created_by_idx
  on public.delivery_route_details(created_by,created_at desc);

alter table public.delivery_route_details enable row level security;
revoke all on public.delivery_route_details from public,anon,authenticated;

create table if not exists public.delivery_pricing_rules (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid references public.organizations(id) on delete cascade,
  trip_type text not null check (trip_type in ('in_city','intercity')),
  base_fee_egp numeric(12,2) not null default 0 check (base_fee_egp >= 0),
  price_per_km_egp numeric(12,2) not null check (price_per_km_egp >= 0),
  minimum_fee_egp numeric(12,2) not null default 0 check (minimum_fee_egp >= 0),
  is_active boolean not null default true,
  effective_from timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists delivery_pricing_global_trip_uidx
  on public.delivery_pricing_rules(trip_type) where organization_id is null and is_active;
create unique index if not exists delivery_pricing_org_trip_uidx
  on public.delivery_pricing_rules(organization_id,trip_type) where organization_id is not null and is_active;
create index if not exists delivery_pricing_rules_org_idx
  on public.delivery_pricing_rules(organization_id,trip_type,is_active,effective_from desc);
alter table public.delivery_pricing_rules enable row level security;
revoke all on public.delivery_pricing_rules from public,anon,authenticated;

create or replace function public.save_customer_parcel_route(
  p_delivery_request_id uuid,
  p_trip_type text,
  p_pickup_address text,
  p_pickup_latitude double precision,
  p_pickup_longitude double precision,
  p_dropoff_address text,
  p_dropoff_latitude double precision,
  p_dropoff_longitude double precision
) returns void
language plpgsql security definer set search_path=''
as $$
declare v_user uuid := auth.uid();
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_trip_type not in ('in_city','intercity')
     or nullif(trim(p_pickup_address),'') is null
     or nullif(trim(p_dropoff_address),'') is null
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
    quoted_delivery_fee_egp=null,pricing_rule_id=null,quote_created_at=null,quote_expires_at=null,
    updated_at=now();
end;
$$;

create or replace function public.get_courier_delivery_route(p_delivery_request_id uuid)
returns table(
  trip_type text,
  pickup_address text,
  pickup_latitude double precision,
  pickup_longitude double precision,
  dropoff_address text,
  dropoff_latitude double precision,
  dropoff_longitude double precision,
  destination_visible boolean
)
language plpgsql stable security definer set search_path=''
as $$
declare v_status text; v_route public.delivery_route_details%rowtype;
begin
  select a.status into v_status
  from public.delivery_courier_assignments a
  where a.delivery_request_id=p_delivery_request_id and a.courier_user_id=auth.uid()
  order by a.offered_at desc limit 1;
  if v_status is null then raise exception 'This delivery is not assigned to you' using errcode='42501'; end if;

  select * into v_route from public.delivery_route_details d
  where d.delivery_request_id=p_delivery_request_id;

  if v_route.delivery_request_id is not null then
    return query select v_route.trip_type,v_route.pickup_address,v_route.pickup_latitude,v_route.pickup_longitude,
      case when v_status in ('picked_up','heading_to_customer','delivered') then v_route.dropoff_address else null end,
      case when v_status in ('picked_up','heading_to_customer','delivered') then v_route.dropoff_latitude else null end,
      case when v_status in ('picked_up','heading_to_customer','delivered') then v_route.dropoff_longitude else null end,
      (v_status in ('picked_up','heading_to_customer','delivered'));
    return;
  end if;

  return query
  select 'in_city'::text,p.pickup_address,p.pickup_latitude,p.pickup_longitude,
    case when v_status in ('picked_up','heading_to_customer','delivered') then h.dropoff_address else null end,
    case when v_status in ('picked_up','heading_to_customer','delivered') then h.dropoff_latitude else null end,
    case when v_status in ('picked_up','heading_to_customer','delivered') then h.dropoff_longitude else null end,
    (v_status in ('picked_up','heading_to_customer','delivered'))
  from public.delivery_request_pickup_locations p
  join public.service_requests d on d.id=p.delivery_request_id
  left join public.delivery_handoff_details h on h.request_id=coalesce(d.parent_request_id,d.id)
  where p.delivery_request_id=p_delivery_request_id;
end;
$$;

create or replace function public.save_delivery_pricing_rule(
  p_organization_id uuid,
  p_trip_type text,
  p_base_fee_egp numeric,
  p_price_per_km_egp numeric,
  p_minimum_fee_egp numeric
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
  if p_trip_type not in ('in_city','intercity')
    or p_base_fee_egp<0 or p_price_per_km_egp<0 or p_minimum_fee_egp<0 then
    raise exception 'Invalid delivery pricing values';
  end if;
  if p_organization_id is null then
    if not private.is_platform_admin() then raise exception 'Platform administrator access required' using errcode='42501'; end if;
  elsif not private.has_org_role(p_organization_id,array['owner','admin','manager'])
    or not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company') then
    raise exception 'Delivery company manager access required' using errcode='42501';
  end if;
  update public.delivery_pricing_rules set is_active=false,updated_at=now()
   where organization_id is not distinct from p_organization_id and trip_type=p_trip_type and is_active;
  insert into public.delivery_pricing_rules(
    organization_id,trip_type,base_fee_egp,price_per_km_egp,minimum_fee_egp,created_by
  ) values(p_organization_id,p_trip_type,p_base_fee_egp,p_price_per_km_egp,p_minimum_fee_egp,auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.calculate_delivery_price(
  p_organization_id uuid,
  p_trip_type text,
  p_road_distance_km numeric
) returns table(pricing_rule_id uuid,base_fee_egp numeric,price_per_km_egp numeric,
  minimum_fee_egp numeric,road_distance_km numeric,delivery_fee_egp numeric)
language plpgsql stable security definer set search_path=''
as $$
declare v_rule public.delivery_pricing_rules%rowtype; v_distance numeric;
begin
  if p_trip_type not in ('in_city','intercity') or p_road_distance_km is null
    or p_road_distance_km<=0 or p_road_distance_km>2000 then
    raise exception 'A valid road distance is required';
  end if;
  if p_organization_id is not null and not exists(
    select 1 from public.organizations where id=p_organization_id and account_type='delivery_company') then
    raise exception 'Invalid delivery company';
  end if;
  select * into v_rule from public.delivery_pricing_rules r
   where r.organization_id=p_organization_id and r.trip_type=p_trip_type and r.is_active
   order by r.effective_from desc limit 1;
  if v_rule.id is null then
    select * into v_rule from public.delivery_pricing_rules r
     where r.organization_id is null and r.trip_type=p_trip_type and r.is_active
     order by r.effective_from desc limit 1;
  end if;
  if v_rule.id is null then raise exception 'No active pricing rule for this route'; end if;
  v_distance:=round(p_road_distance_km,2);
  return query select v_rule.id,v_rule.base_fee_egp,v_rule.price_per_km_egp,
    v_rule.minimum_fee_egp,v_distance,
    greatest(v_rule.minimum_fee_egp,round(v_rule.base_fee_egp+v_distance*v_rule.price_per_km_egp,2));
end;
$$;

revoke all on function public.save_customer_parcel_route(uuid,text,text,double precision,double precision,text,double precision,double precision) from public,anon;
revoke all on function public.get_courier_delivery_route(uuid) from public,anon;
revoke all on function public.save_delivery_pricing_rule(uuid,text,numeric,numeric,numeric) from public,anon;
revoke all on function public.calculate_delivery_price(uuid,text,numeric) from public,anon;
grant execute on function public.save_customer_parcel_route(uuid,text,text,double precision,double precision,text,double precision,double precision) to authenticated;
grant execute on function public.get_courier_delivery_route(uuid) to authenticated;
grant execute on function public.save_delivery_pricing_rule(uuid,text,numeric,numeric,numeric) to authenticated;
grant execute on function public.calculate_delivery_price(uuid,text,numeric) to service_role;
