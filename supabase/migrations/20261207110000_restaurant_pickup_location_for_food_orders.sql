-- Restaurant pickup point used to quote and dispatch delivery for customer food orders.
create table if not exists public.restaurant_pickup_locations (
  organization_id uuid primary key references public.organizations(id) on delete cascade,
  pickup_address text not null check (length(trim(pickup_address)) between 3 and 500),
  pickup_latitude double precision not null check (pickup_latitude between -90 and 90),
  pickup_longitude double precision not null check (pickup_longitude between -180 and 180),
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);
alter table public.restaurant_pickup_locations enable row level security;
revoke all on public.restaurant_pickup_locations from public,anon,authenticated;

create or replace function public.get_restaurant_pickup_location(p_restaurant_organization_id uuid)
returns table(pickup_address text,pickup_latitude double precision,pickup_longitude double precision,updated_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
  if not private.is_org_member(p_restaurant_organization_id)
    or not exists(select 1 from public.organizations where id=p_restaurant_organization_id and account_type='restaurant') then
    raise exception 'Restaurant membership required' using errcode='42501';
  end if;
  return query select p.pickup_address,p.pickup_latitude,p.pickup_longitude,p.updated_at
    from public.restaurant_pickup_locations p where p.organization_id=p_restaurant_organization_id;
end;
$$;

create or replace function public.save_restaurant_pickup_location(
  p_restaurant_organization_id uuid,p_pickup_address text,
  p_pickup_latitude double precision,p_pickup_longitude double precision
)
returns void language plpgsql security definer set search_path=''
as $$
begin
  if not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
    or not exists(select 1 from public.organizations where id=p_restaurant_organization_id and account_type='restaurant') then
    raise exception 'Restaurant manager access required' using errcode='42501';
  end if;
  if nullif(trim(p_pickup_address),'') is null
    or length(trim(p_pickup_address))>500
    or p_pickup_latitude is null or p_pickup_latitude not between -90 and 90
    or p_pickup_longitude is null or p_pickup_longitude not between -180 and 180 then
    raise exception 'عنوان وموقع استلام المطعم مطلوبان ويجب أن يكونا صحيحين';
  end if;
  insert into public.restaurant_pickup_locations(organization_id,pickup_address,pickup_latitude,pickup_longitude,updated_by,updated_at)
  values(p_restaurant_organization_id,trim(p_pickup_address),p_pickup_latitude,p_pickup_longitude,auth.uid(),now())
  on conflict(organization_id) do update set
    pickup_address=excluded.pickup_address,pickup_latitude=excluded.pickup_latitude,
    pickup_longitude=excluded.pickup_longitude,updated_by=excluded.updated_by,updated_at=now();
end;
$$;

-- Backfill/update route details for open food orders whenever the restaurant saves its pickup point.
create or replace function private.sync_open_food_order_delivery_routes()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_order record;
begin
  for v_order in
    select child.id as delivery_request_id,parent.created_by,h.dropoff_address,h.dropoff_latitude,h.dropoff_longitude
    from public.service_requests parent
    join public.service_requests child on child.parent_request_id=parent.id and child.request_type='delivery'
    join public.delivery_handoff_details h on h.request_id=parent.id
    where parent.organization_id=new.organization_id and parent.request_type='food_order'
      and parent.status='open' and child.status='open'
      and not exists(select 1 from public.offers o where o.request_id=child.id)
      and not exists(select 1 from public.delivery_courier_assignments a where a.delivery_request_id=child.id)
  loop
    insert into public.delivery_route_details(
      delivery_request_id,created_by,trip_type,pickup_address,pickup_latitude,pickup_longitude,
      dropoff_address,dropoff_latitude,dropoff_longitude
    ) values(
      v_order.delivery_request_id,v_order.created_by,'in_city',new.pickup_address,new.pickup_latitude,new.pickup_longitude,
      v_order.dropoff_address,v_order.dropoff_latitude,v_order.dropoff_longitude
    )
    on conflict(delivery_request_id) do update set
      pickup_address=excluded.pickup_address,pickup_latitude=excluded.pickup_latitude,
      pickup_longitude=excluded.pickup_longitude,dropoff_address=excluded.dropoff_address,
      dropoff_latitude=excluded.dropoff_latitude,dropoff_longitude=excluded.dropoff_longitude,
      road_distance_meters=null,road_duration_seconds=null,route_geometry=null,route_provider=null,
      quoted_delivery_fee_egp=null,pricing_rule_id=null,quote_created_at=null,quote_expires_at=null,updated_at=now();
  end loop;
  return new;
end;
$$;
drop trigger if exists sync_open_food_order_delivery_routes on public.restaurant_pickup_locations;
create trigger sync_open_food_order_delivery_routes
after insert or update on public.restaurant_pickup_locations
for each row execute function private.sync_open_food_order_delivery_routes();
revoke all on function private.sync_open_food_order_delivery_routes() from public,anon,authenticated;

-- Save the customer's private handoff details and, for food orders, create the
-- delivery child route from the restaurant's configured pickup point.
create or replace function public.save_delivery_handoff(
  p_request_id uuid,p_contact_name text,p_contact_phone text,p_dropoff_address text,
  p_dropoff_latitude double precision,p_dropoff_longitude double precision
)
returns void language plpgsql security definer set search_path=''
as $$
declare
  v_user uuid:=auth.uid();
  v_org_id uuid;
  v_request_type text;
  v_request_created_by uuid;
  v_delivery_request_id uuid;
  v_pickup public.restaurant_pickup_locations%rowtype;
begin
  if v_user is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  select r.organization_id,r.request_type,r.created_by into v_org_id,v_request_type,v_request_created_by
  from public.service_requests r where r.id=p_request_id;
  if v_org_id is null or v_request_type not in ('food_order','delivery') then
    raise exception 'Delivery request not found';
  end if;
  if v_request_created_by is distinct from v_user then
    raise exception 'Only the request owner can save delivery details' using errcode='42501';
  end if;
  if nullif(trim(p_contact_name),'') is null or nullif(trim(p_contact_phone),'') is null
    or nullif(trim(p_dropoff_address),'') is null
    or p_dropoff_latitude is null or p_dropoff_longitude is null
    or p_dropoff_latitude not between -90 and 90 or p_dropoff_longitude not between -180 and 180 then
    raise exception 'Complete contact and map details are required';
  end if;
  insert into public.delivery_handoff_details(
    request_id,contact_name,contact_phone,dropoff_address,dropoff_latitude,dropoff_longitude,updated_at
  ) values(p_request_id,trim(p_contact_name),trim(p_contact_phone),trim(p_dropoff_address),p_dropoff_latitude,p_dropoff_longitude,now())
  on conflict(request_id) do update set
    contact_name=excluded.contact_name,contact_phone=excluded.contact_phone,
    dropoff_address=excluded.dropoff_address,dropoff_latitude=excluded.dropoff_latitude,
    dropoff_longitude=excluded.dropoff_longitude,updated_at=now();

  if v_request_type='food_order' then
    select id into v_delivery_request_id from public.service_requests
    where parent_request_id=p_request_id and request_type='delivery' and status='open'
    order by created_at limit 1;
    select * into v_pickup from public.restaurant_pickup_locations where organization_id=v_org_id;
    if v_delivery_request_id is not null and v_pickup.organization_id is not null then
      insert into public.delivery_route_details(
        delivery_request_id,created_by,trip_type,pickup_address,pickup_latitude,pickup_longitude,
        dropoff_address,dropoff_latitude,dropoff_longitude
      ) values(
        v_delivery_request_id,v_user,'in_city',v_pickup.pickup_address,v_pickup.pickup_latitude,v_pickup.pickup_longitude,
        trim(p_dropoff_address),p_dropoff_latitude,p_dropoff_longitude
      )
      on conflict(delivery_request_id) do update set
        pickup_address=excluded.pickup_address,pickup_latitude=excluded.pickup_latitude,
        pickup_longitude=excluded.pickup_longitude,dropoff_address=excluded.dropoff_address,
        dropoff_latitude=excluded.dropoff_latitude,dropoff_longitude=excluded.dropoff_longitude,
        road_distance_meters=null,road_duration_seconds=null,route_geometry=null,route_provider=null,
        quoted_delivery_fee_egp=null,pricing_rule_id=null,quote_created_at=null,quote_expires_at=null,updated_at=now();
    end if;
  end if;
end;
$$;

revoke all on function public.get_restaurant_pickup_location(uuid) from public,anon;
revoke all on function public.save_restaurant_pickup_location(uuid,text,double precision,double precision) from public,anon;
revoke all on function public.save_delivery_handoff(uuid,text,text,text,double precision,double precision) from public,anon;
grant execute on function public.get_restaurant_pickup_location(uuid) to authenticated;
grant execute on function public.save_restaurant_pickup_location(uuid,text,double precision,double precision) to authenticated;
grant execute on function public.save_delivery_handoff(uuid,text,text,text,double precision,double precision) to authenticated;
