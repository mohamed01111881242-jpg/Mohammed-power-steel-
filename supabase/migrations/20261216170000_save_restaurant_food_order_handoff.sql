-- Persist customer handoff data for restaurant food orders.
-- This RPC is intentionally separate from the delivery-company/courier read paths.
create or replace function public.save_food_order_handoff(
  p_request_id uuid,
  p_restaurant_organization_id uuid,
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
  v_request public.service_requests%rowtype;
begin
  if (select auth.uid()) is null then
    raise exception 'Sign in is required' using errcode = '42501';
  end if;

  select r.* into v_request
  from public.service_requests r
  where r.id = p_request_id
    and r.request_type = 'food_order'
    and r.targeted_provider_organization_id = p_restaurant_organization_id
  for update;

  if v_request.id is null then
    raise exception 'Food order for the selected restaurant was not found';
  end if;

  if v_request.created_by is distinct from (select auth.uid())
     and not private.is_org_member(v_request.organization_id) then
    raise exception 'Customer access required' using errcode = '42501';
  end if;

  if not exists (
    select 1 from public.organizations o
    where o.id = p_restaurant_organization_id
      and o.account_type = 'restaurant'
  ) then
    raise exception 'Selected provider is not a restaurant';
  end if;

  if nullif(trim(p_contact_name), '') is null
     or length(regexp_replace(coalesce(p_contact_phone, ''), '[^0-9]', '', 'g')) not between 8 and 15
     or nullif(trim(p_dropoff_address), '') is null
     or nullif(trim(p_dropoff_city), '') is null
     or p_dropoff_latitude is null or p_dropoff_latitude not between -90 and 90
     or p_dropoff_longitude is null or p_dropoff_longitude not between -180 and 180 then
    raise exception 'Complete contact, city, address and valid map coordinates are required';
  end if;

  insert into public.delivery_handoff_details (
    request_id, contact_name, contact_phone, dropoff_address,
    dropoff_latitude, dropoff_longitude, dropoff_city, updated_at
  ) values (
    p_request_id, trim(p_contact_name), trim(p_contact_phone), trim(p_dropoff_address),
    p_dropoff_latitude, p_dropoff_longitude, trim(p_dropoff_city), now()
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

revoke all on function public.save_food_order_handoff(
  uuid,uuid,text,text,text,double precision,double precision,text
) from public, anon;
grant execute on function public.save_food_order_handoff(
  uuid,uuid,text,text,text,double precision,double precision,text
) to authenticated;
