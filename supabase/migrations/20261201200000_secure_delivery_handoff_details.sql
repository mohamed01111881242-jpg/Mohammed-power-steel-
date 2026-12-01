-- Private customer handoff details for delivery requests.
-- Exact address, phone and coordinates are available only to the customer and
-- a delivery provider organization with an accepted offer for that request.
create table if not exists public.delivery_handoff_details (
  request_id uuid primary key references public.service_requests(id) on delete cascade,
  contact_name text not null check (length(trim(contact_name)) between 2 and 120),
  contact_phone text not null check (length(regexp_replace(contact_phone, '[^0-9+]', '', 'g')) between 8 and 18),
  dropoff_address text not null check (length(trim(dropoff_address)) between 5 and 500),
  dropoff_latitude double precision not null check (dropoff_latitude between -90 and 90),
  dropoff_longitude double precision not null check (dropoff_longitude between -180 and 180),
  updated_at timestamptz not null default now()
);

alter table public.delivery_handoff_details enable row level security;
revoke all on public.delivery_handoff_details from public, anon, authenticated;

create or replace function public.save_delivery_handoff(
  p_request_id uuid,
  p_contact_name text,
  p_contact_phone text,
  p_dropoff_address text,
  p_dropoff_latitude double precision,
  p_dropoff_longitude double precision
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

  if v_org_id is null or v_request_type not in ('food_order', 'delivery') then
    raise exception 'Delivery request not found';
  end if;

  if not private.is_org_member(v_org_id) then
    raise exception 'Customer access required' using errcode = '42501';
  end if;

  if nullif(trim(p_contact_name), '') is null
     or nullif(trim(p_contact_phone), '') is null
     or nullif(trim(p_dropoff_address), '') is null
     or p_dropoff_latitude is null or p_dropoff_longitude is null
     or p_dropoff_latitude not between -90 and 90
     or p_dropoff_longitude not between -180 and 180 then
    raise exception 'Complete contact and map details are required';
  end if;

  insert into public.delivery_handoff_details (
    request_id, contact_name, contact_phone, dropoff_address,
    dropoff_latitude, dropoff_longitude, updated_at
  ) values (
    p_request_id, trim(p_contact_name), trim(p_contact_phone), trim(p_dropoff_address),
    p_dropoff_latitude, p_dropoff_longitude, now()
  )
  on conflict (request_id) do update set
    contact_name = excluded.contact_name,
    contact_phone = excluded.contact_phone,
    dropoff_address = excluded.dropoff_address,
    dropoff_latitude = excluded.dropoff_latitude,
    dropoff_longitude = excluded.dropoff_longitude,
    updated_at = now();
end;
$$;

create or replace function public.get_delivery_handoff(p_delivery_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request public.service_requests%rowtype;
  v_customer_org uuid;
  v_details public.delivery_handoff_details%rowtype;
  v_allowed boolean := false;
begin
  if (select auth.uid()) is null then
    raise exception 'Sign in is required' using errcode = '42501';
  end if;

  select * into v_request
  from public.service_requests r
  where r.id = p_delivery_request_id
    and r.request_type = 'delivery';

  if v_request.id is null then
    raise exception 'Delivery request not found';
  end if;

  v_customer_org := coalesce(v_request.parent_request_id, v_request.id);

  select d.* into v_details
  from public.delivery_handoff_details d
  where d.request_id = v_customer_org;

  if v_details.request_id is null then
    raise exception 'Customer delivery details are not available yet';
  end if;

  select r.organization_id into v_customer_org
  from public.service_requests r
  where r.id = v_details.request_id;

  if private.is_org_member(v_customer_org) then
    v_allowed := true;
  else
    select exists (
      select 1
      from public.offers o
      join public.organizations provider_org
        on provider_org.id = o.provider_organization_id
       and provider_org.account_type = 'delivery_company'
      where o.request_id = p_delivery_request_id
        and o.status = 'accepted'
        and private.is_org_member(o.provider_organization_id)
    ) into v_allowed;
  end if;

  if not v_allowed then
    raise exception 'Delivery handoff details are available only to the customer and the accepted delivery provider'
      using errcode = '42501';
  end if;

  return jsonb_build_object(
    'contact_name', v_details.contact_name,
    'contact_phone', v_details.contact_phone,
    'dropoff_address', v_details.dropoff_address,
    'dropoff_latitude', v_details.dropoff_latitude,
    'dropoff_longitude', v_details.dropoff_longitude,
    'map_url', 'https://www.openstreetmap.org/?mlat=' || v_details.dropoff_latitude::text ||
      '&mlon=' || v_details.dropoff_longitude::text || '#map=17/' ||
      v_details.dropoff_latitude::text || '/' || v_details.dropoff_longitude::text
  );
end;
$$;

revoke all on function public.save_delivery_handoff(uuid,text,text,text,double precision,double precision) from public, anon;
revoke all on function public.get_delivery_handoff(uuid) from public, anon;
grant execute on function public.save_delivery_handoff(uuid,text,text,text,double precision,double precision) to authenticated;
grant execute on function public.get_delivery_handoff(uuid) to authenticated;
