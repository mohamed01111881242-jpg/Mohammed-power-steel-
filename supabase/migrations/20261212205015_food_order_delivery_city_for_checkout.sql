
alter table public.delivery_handoff_details
  add column if not exists dropoff_city text;

create or replace function public.save_food_order_handoff(
  p_request_id uuid,
  p_contact_name text,
  p_contact_phone text,
  p_dropoff_address text,
  p_dropoff_latitude double precision,
  p_dropoff_longitude double precision,
  p_dropoff_city text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_org_id uuid;
  v_request_type text;
begin
  if (select auth.uid()) is null then
    raise exception 'Sign in is required' using errcode = '42501';
  end if;

  select r.organization_id, r.request_type
    into v_org_id, v_request_type
  from public.service_requests r
  where r.id = p_request_id;

  if v_org_id is null or v_request_type <> 'food_order' then
    raise exception 'Food order not found';
  end if;

  if not private.is_org_member(v_org_id) then
    raise exception 'Customer access required' using errcode = '42501';
  end if;

  if nullif(trim(p_contact_name), '') is null
     or nullif(trim(p_contact_phone), '') is null
     or nullif(trim(p_dropoff_address), '') is null
     or nullif(trim(p_dropoff_city), '') is null
     or p_dropoff_latitude is null or p_dropoff_longitude is null
     or p_dropoff_latitude not between -90 and 90
     or p_dropoff_longitude not between -180 and 180 then
    raise exception 'Complete contact, city and map details are required';
  end if;

  insert into public.delivery_handoff_details (
    request_id, contact_name, contact_phone, dropoff_address,
    dropoff_latitude, dropoff_longitude, dropoff_city, updated_at
  ) values (
    p_request_id, trim(p_contact_name), trim(p_contact_phone),
    trim(p_dropoff_address), p_dropoff_latitude, p_dropoff_longitude,
    trim(p_dropoff_city), now()
  )
  on conflict (request_id) do update set
    contact_name = excluded.contact_name,
    contact_phone = excluded.contact_phone,
    dropoff_address = excluded.dropoff_address,
    dropoff_latitude = excluded.dropoff_latitude,
    dropoff_longitude = excluded.dropoff_longitude,
    dropoff_city = excluded.dropoff_city,
    updated_at = now();
end;
$function$;

revoke execute on function public.save_food_order_handoff(uuid,text,text,text,double precision,double precision,text) from public, anon;
grant execute on function public.save_food_order_handoff(uuid,text,text,text,double precision,double precision,text) to authenticated;

drop function public.list_restaurant_ready_food_orders(uuid);

create function public.list_restaurant_ready_food_orders(p_restaurant_organization_id uuid)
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
  dropoff_longitude double precision,
  dropoff_city text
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
         h.dropoff_latitude, h.dropoff_longitude, h.dropoff_city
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

revoke execute on function public.list_restaurant_ready_food_orders(uuid) from public, anon;
grant execute on function public.list_restaurant_ready_food_orders(uuid) to authenticated;
