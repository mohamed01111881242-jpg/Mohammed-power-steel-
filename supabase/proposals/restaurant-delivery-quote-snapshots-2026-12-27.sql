-- PROPOSAL ONLY: trusted restaurant pickup point and short-lived road-route quote snapshots.
-- Apply only after PR #67's pricing-policy proposal on disposable PostgreSQL.
-- No live provider is assumed; the Edge Function fails closed without server env configuration.

create table if not exists public.restaurant_delivery_pickup_locations (
  restaurant_organization_id uuid primary key references public.organizations(id) on delete cascade,
  pickup_address text not null check (char_length(btrim(pickup_address)) between 5 and 500),
  pickup_city text not null check (char_length(btrim(pickup_city)) between 2 and 120),
  pickup_latitude double precision not null check (pickup_latitude between -90 and 90),
  pickup_longitude double precision not null check (pickup_longitude between -180 and 180),
  gps_accuracy_m double precision not null check (gps_accuracy_m between 0 and 100),
  location_version integer not null default 1 check (location_version > 0),
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.restaurant_delivery_pickup_locations enable row level security;
drop policy if exists restaurant_pickup_manager_read on public.restaurant_delivery_pickup_locations;
create policy restaurant_pickup_manager_read
  on public.restaurant_delivery_pickup_locations
  for select to authenticated
  using (private.has_org_role(restaurant_organization_id,array['owner','admin','manager']));
revoke all on public.restaurant_delivery_pickup_locations from public,anon,authenticated;
grant select on public.restaurant_delivery_pickup_locations to authenticated,service_role;

create or replace function public.save_restaurant_delivery_pickup_location(
  p_restaurant_organization_id uuid,
  p_pickup_address text,
  p_pickup_city text,
  p_pickup_latitude double precision,
  p_pickup_longitude double precision,
  p_gps_accuracy_m double precision
)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare v_version integer;
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager']) then
    raise exception 'Restaurant manager access required' using errcode='42501';
  end if;
  if not exists(select 1 from public.organizations
    where id=p_restaurant_organization_id and account_type='restaurant' and is_listed=true) then
    raise exception 'A listed restaurant is required' using errcode='22023';
  end if;
  if nullif(btrim(p_pickup_address),'') is null or char_length(btrim(p_pickup_address)) not between 5 and 500
     or nullif(btrim(p_pickup_city),'') is null or char_length(btrim(p_pickup_city)) not between 2 and 120
     or p_pickup_latitude is null or p_pickup_latitude not between -90 and 90
     or p_pickup_longitude is null or p_pickup_longitude not between -180 and 180
     or p_gps_accuracy_m is null or p_gps_accuracy_m not between 0 and 100 then
    raise exception 'Verified pickup address and GPS accuracy of 100m or better are required' using errcode='22023';
  end if;
  insert into public.restaurant_delivery_pickup_locations(
    restaurant_organization_id,pickup_address,pickup_city,pickup_latitude,pickup_longitude,
    gps_accuracy_m,location_version,updated_by,updated_at
  ) values (
    p_restaurant_organization_id,btrim(p_pickup_address),btrim(p_pickup_city),
    p_pickup_latitude,p_pickup_longitude,p_gps_accuracy_m,1,(select auth.uid()),now()
  )
  on conflict(restaurant_organization_id) do update set
    pickup_address=excluded.pickup_address,pickup_city=excluded.pickup_city,
    pickup_latitude=excluded.pickup_latitude,pickup_longitude=excluded.pickup_longitude,
    gps_accuracy_m=excluded.gps_accuracy_m,
    location_version=public.restaurant_delivery_pickup_locations.location_version+1,
    updated_by=(select auth.uid()),updated_at=now()
  returning location_version into v_version;
  return v_version;
end;
$function$;

revoke all on function public.save_restaurant_delivery_pickup_location(uuid,text,text,double precision,double precision,double precision) from public,anon;
grant execute on function public.save_restaurant_delivery_pickup_location(uuid,text,text,double precision,double precision,double precision) to authenticated;

create table if not exists public.restaurant_delivery_quotes (
  id uuid primary key default gen_random_uuid(),
  customer_user_id uuid not null references auth.users(id) on delete cascade,
  restaurant_organization_id uuid not null references public.organizations(id) on delete cascade,
  pickup_location_version integer not null check (pickup_location_version > 0),
  pickup_latitude double precision not null check (pickup_latitude between -90 and 90),
  pickup_longitude double precision not null check (pickup_longitude between -180 and 180),
  dropoff_latitude double precision not null check (dropoff_latitude between -90 and 90),
  dropoff_longitude double precision not null check (dropoff_longitude between -180 and 180),
  route_distance_meters bigint not null check (route_distance_meters > 0),
  route_duration_seconds integer not null check (route_duration_seconds >= 0),
  route_provider text not null check (char_length(route_provider) between 1 and 80),
  route_version text not null check (char_length(route_version) between 1 and 80),
  policy_version integer not null check (policy_version > 0),
  policy_snapshot jsonb not null check (jsonb_typeof(policy_snapshot)='object'),
  delivery_fee_piasters integer not null check (delivery_fee_piasters between 0 and 100000000),
  currency text not null default 'EGP' check (currency='EGP'),
  quoted_at timestamptz not null default now(),
  expires_at timestamptz not null,
  consumed_by_request_id uuid unique references public.service_requests(id) on delete set null,
  consumed_at timestamptz,
  created_at timestamptz not null default now(),
  check (expires_at > quoted_at),
  check ((consumed_by_request_id is null) = (consumed_at is null))
);

create index if not exists restaurant_delivery_quotes_customer_recent_idx
  on public.restaurant_delivery_quotes(customer_user_id,created_at desc);
create index if not exists restaurant_delivery_quotes_restaurant_recent_idx
  on public.restaurant_delivery_quotes(restaurant_organization_id,created_at desc);
alter table public.restaurant_delivery_quotes enable row level security;
revoke all on public.restaurant_delivery_quotes from public,anon,authenticated;
grant select,insert,update on public.restaurant_delivery_quotes to service_role;
