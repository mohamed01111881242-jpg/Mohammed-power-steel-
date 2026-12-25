
create or replace function public.list_restaurant_ready_food_orders(p_restaurant_organization_id uuid)
returns table (
  request_id uuid,
  request_title text,
  request_details text,
  restaurant_city text,
  created_at timestamptz,
  contact_name text,
  contact_phone text,
  dropoff_address text,
  dropoff_latitude double precision,
  dropoff_longitude double precision
)
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_restaurant_organization_id, array['owner','admin','manager'])
     or not exists (
       select 1 from public.organizations o
       where o.id = p_restaurant_organization_id and o.account_type = 'restaurant'
     ) then
    raise exception 'Restaurant manager access required' using errcode = '42501';
  end if;

  return query
  select r.id, r.title, r.details, r.city, r.created_at,
         h.contact_name, h.contact_phone, h.dropoff_address,
         h.dropoff_latitude, h.dropoff_longitude
  from public.service_requests r
  join public.offers accepted_offer
    on accepted_offer.request_id = r.id
   and accepted_offer.provider_organization_id = p_restaurant_organization_id
   and accepted_offer.status = 'accepted'
  join public.delivery_handoff_details h on h.request_id = r.id
  where r.request_type = 'food_order'
    and r.status = 'in_progress'
    and not exists (
      select 1 from public.service_requests delivery_request
      where delivery_request.request_type = 'delivery'
        and delivery_request.parent_request_id = r.id
    )
  order by r.created_at desc;
end;
$function$;

create or replace function public.create_restaurant_food_order_delivery_request(
  p_restaurant_organization_id uuid,
  p_food_order_request_id uuid,
  p_title text,
  p_pickup_address text,
  p_pickup_latitude double precision,
  p_pickup_longitude double precision,
  p_ready_at timestamptz,
  p_dropoff_city text,
  p_notes text default null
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
     or not private.has_org_role(p_restaurant_organization_id, array['owner','admin','manager'])
     or not exists (
       select 1 from public.organizations o
       where o.id = p_restaurant_organization_id and o.account_type = 'restaurant'
     ) then
    raise exception 'Restaurant manager access required' using errcode = '42501';
  end if;

  select * into v_order
  from public.service_requests r
  where r.id = p_food_order_request_id
    and r.request_type = 'food_order'
    and r.status = 'in_progress'
  for update;

  if v_order.id is null or not exists (
    select 1 from public.offers o
    where o.request_id = v_order.id
      and o.provider_organization_id = p_restaurant_organization_id
      and o.status = 'accepted'
  ) then
    raise exception 'Accepted food order for this restaurant was not found' using errcode = '42501';
  end if;

  select * into v_handoff
  from public.delivery_handoff_details h
  where h.request_id = v_order.id;

  if v_handoff.request_id is null then
    raise exception 'Customer delivery details are not available for this order';
  end if;

  select o.city into v_restaurant_city
  from public.organizations o
  where o.id = p_restaurant_organization_id;

  if nullif(trim(p_title), '') is null
     or nullif(trim(p_pickup_address), '') is null
     or nullif(trim(p_dropoff_city), '') is null
     or nullif(trim(v_restaurant_city), '') is null
     or p_pickup_latitude is null or p_pickup_latitude not between -90 and 90
     or p_pickup_longitude is null or p_pickup_longitude not between -180 and 180
     or p_ready_at is null then
    raise exception 'Complete pickup, ready time and delivery city details are required';
  end if;

  select r.id into v_delivery_request_id
  from public.service_requests r
  where r.request_type = 'delivery'
    and r.parent_request_id = v_order.id
  limit 1;

  if v_delivery_request_id is not null then
    return v_delivery_request_id;
  end if;

  v_trip_type := case
    when lower(trim(v_restaurant_city)) = lower(trim(p_dropoff_city)) then 'in_city'
    else 'intercity'
  end;

  insert into public.service_requests(
    organization_id, created_by, request_type, title, details, city,
    status, is_public, parent_request_id
  )
  values(
    p_restaurant_organization_id, (select auth.uid()), 'delivery',
    'طلب توصيل خارجي: ' || left(trim(p_title), 150),
    coalesce(nullif(trim(p_notes), ''), 'طلب توصيل مرتبط بطلب طعام مقبول داخل معارف.'),
    trim(v_restaurant_city), 'open', false, v_order.id
  )
  returning id into v_delivery_request_id;

  insert into public.delivery_request_pickup_locations(
    delivery_request_id, restaurant_organization_id, pickup_address,
    pickup_latitude, pickup_longitude, ready_at
  )
  values(
    v_delivery_request_id, p_restaurant_organization_id, trim(p_pickup_address),
    p_pickup_latitude, p_pickup_longitude, p_ready_at
  );

  insert into public.delivery_route_details(
    delivery_request_id, created_by, trip_type,
    pickup_address, pickup_latitude, pickup_longitude,
    dropoff_address, dropoff_latitude, dropoff_longitude, dropoff_city
  )
  values(
    v_delivery_request_id, (select auth.uid()), v_trip_type,
    trim(p_pickup_address), p_pickup_latitude, p_pickup_longitude,
    v_handoff.dropoff_address, v_handoff.dropoff_latitude,
    v_handoff.dropoff_longitude, trim(p_dropoff_city)
  );

  return v_delivery_request_id;
end;
$function$;

revoke execute on function public.list_restaurant_ready_food_orders(uuid) from public, anon;
grant execute on function public.list_restaurant_ready_food_orders(uuid) to authenticated;
revoke execute on function public.create_restaurant_food_order_delivery_request(uuid,uuid,text,text,double precision,double precision,timestamptz,text,text) from public, anon;
grant execute on function public.create_restaurant_food_order_delivery_request(uuid,uuid,text,text,double precision,double precision,timestamptz,text,text) to authenticated;
