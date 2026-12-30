-- Standalone restaurant courier requests with explicit price negotiation.
-- Destination GPS is optional; area tariffs are used when no destination pin is supplied.
create table if not exists public.restaurant_courier_area_tariffs (
  id uuid primary key default gen_random_uuid(),
  destination_city text not null check (length(trim(destination_city)) between 2 and 100),
  destination_area text not null check (length(trim(destination_area)) between 2 and 120),
  base_fee_egp numeric(12,2) not null check (base_fee_egp > 0),
  is_active boolean not null default true,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists restaurant_courier_area_tariffs_active_uidx
  on public.restaurant_courier_area_tariffs(lower(trim(destination_city)),lower(trim(destination_area)))
  where is_active;
alter table public.restaurant_courier_area_tariffs enable row level security;
revoke all on public.restaurant_courier_area_tariffs from public,anon,authenticated;

create table if not exists public.restaurant_courier_requests (
  id uuid primary key default gen_random_uuid(),
  restaurant_organization_id uuid not null references public.organizations(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete restrict,
  title text not null check (length(trim(title)) between 3 and 180),
  pickup_address text not null check (length(trim(pickup_address)) between 3 and 500),
  pickup_latitude double precision not null check (pickup_latitude between -90 and 90),
  pickup_longitude double precision not null check (pickup_longitude between -180 and 180),
  destination_city text not null check (length(trim(destination_city)) between 2 and 100),
  destination_area text not null check (length(trim(destination_area)) between 2 and 120),
  destination_address text,
  destination_latitude double precision,
  destination_longitude double precision,
  notes text,
  tariff_id uuid references public.restaurant_courier_area_tariffs(id) on delete restrict,
  initial_price_egp numeric(12,2) not null check (initial_price_egp > 0),
  agreed_price_egp numeric(12,2),
  status text not null default 'open'
    check (status in ('open','price_countered','accepted','rejected','cancelled','completed')),
  selected_courier_user_id uuid references auth.users(id) on delete restrict,
  accepted_offer_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  accepted_at timestamptz,
  check ((destination_latitude is null) = (destination_longitude is null)),
  check (destination_latitude is null or destination_latitude between -90 and 90),
  check (destination_longitude is null or destination_longitude between -180 and 180),
  check (agreed_price_egp is null or agreed_price_egp > 0),
  check (status <> 'accepted' or (selected_courier_user_id is not null and agreed_price_egp is not null and accepted_at is not null))
);
create index if not exists restaurant_courier_requests_restaurant_idx
  on public.restaurant_courier_requests(restaurant_organization_id,created_at desc);
create index if not exists restaurant_courier_requests_open_idx
  on public.restaurant_courier_requests(status,created_at desc)
  where status in ('open','price_countered');
alter table public.restaurant_courier_requests enable row level security;
revoke all on public.restaurant_courier_requests from public,anon,authenticated;

create table if not exists public.restaurant_courier_price_offers (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.restaurant_courier_requests(id) on delete cascade,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  proposed_price_egp numeric(12,2) not null check (proposed_price_egp > 0),
  reason text not null check (length(trim(reason)) between 3 and 500),
  status text not null default 'pending' check (status in ('pending','accepted','rejected','superseded')),
  created_at timestamptz not null default now(),
  decided_at timestamptz,
  unique(request_id,courier_user_id,id)
);
create index if not exists restaurant_courier_price_offers_request_idx
  on public.restaurant_courier_price_offers(request_id,created_at desc);
alter table public.restaurant_courier_price_offers enable row level security;
revoke all on public.restaurant_courier_price_offers from public,anon,authenticated;

create or replace function public.save_restaurant_courier_area_tariff(
 p_destination_city text,p_destination_area text,p_base_fee_egp numeric
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
 if not private.is_platform_admin() then raise exception 'Platform administrator access required' using errcode='42501'; end if;
 if nullif(trim(p_destination_city),'') is null or nullif(trim(p_destination_area),'') is null
   or p_base_fee_egp is null or p_base_fee_egp<=0 then raise exception 'Valid destination area and positive tariff are required'; end if;
 update public.restaurant_courier_area_tariffs set is_active=false,updated_at=now()
  where lower(trim(destination_city))=lower(trim(p_destination_city))
    and lower(trim(destination_area))=lower(trim(p_destination_area)) and is_active;
 insert into public.restaurant_courier_area_tariffs(destination_city,destination_area,base_fee_egp,created_by)
 values(trim(p_destination_city),trim(p_destination_area),p_base_fee_egp,auth.uid()) returning id into v_id;
 return v_id;
end; $$;

create or replace function public.create_restaurant_standalone_courier_request(
 p_restaurant_organization_id uuid,p_title text,p_destination_city text,p_destination_area text,
 p_destination_address text default null,p_destination_latitude double precision default null,
 p_destination_longitude double precision default null,p_initial_price_egp numeric default null,p_notes text default null
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_pickup public.delivery_request_pickup_locations%rowtype;
 v_tariff public.restaurant_courier_area_tariffs%rowtype;v_id uuid;v_price numeric;
begin
 if auth.uid() is null or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
  or not exists(select 1 from public.organizations where id=p_restaurant_organization_id and account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 if nullif(trim(p_title),'') is null or nullif(trim(p_destination_city),'') is null or nullif(trim(p_destination_area),'') is null then
  raise exception 'Delivery title, destination city and area are required'; end if;
 if (p_destination_latitude is null) <> (p_destination_longitude is null)
  or p_destination_latitude is not null and (p_destination_latitude not between -90 and 90 or p_destination_longitude not between -180 and 180) then
  raise exception 'Destination GPS pin is invalid'; end if;
 select * into v_pickup from public.delivery_request_pickup_locations
  where restaurant_organization_id=p_restaurant_organization_id
  order by updated_at desc limit 1;
 if v_pickup.delivery_request_id is null or v_pickup.pickup_latitude is null or v_pickup.pickup_longitude is null then
  raise exception 'Save the restaurant pickup GPS before requesting a courier'; end if;
 select * into v_tariff from public.restaurant_courier_area_tariffs
  where is_active and lower(trim(destination_city))=lower(trim(p_destination_city))
   and lower(trim(destination_area))=lower(trim(p_destination_area))
  order by updated_at desc limit 1;
 if p_destination_latitude is null and v_tariff.id is null then
  raise exception 'No active tariff is configured for this destination area';
 end if;
 if v_tariff.id is null and (p_initial_price_egp is null or p_initial_price_egp<=0) then
  raise exception 'Enter a positive initial price when no destination tariff is configured';
 end if;
 v_price:=coalesce(p_initial_price_egp,v_tariff.base_fee_egp);
 if v_price<=0 then raise exception 'Initial delivery price must be positive'; end if;
 insert into public.restaurant_courier_requests(
  restaurant_organization_id,created_by,title,pickup_address,pickup_latitude,pickup_longitude,
  destination_city,destination_area,destination_address,destination_latitude,destination_longitude,
  notes,tariff_id,initial_price_egp
 ) values(
  p_restaurant_organization_id,auth.uid(),trim(p_title),v_pickup.pickup_address,v_pickup.pickup_latitude,v_pickup.pickup_longitude,
  trim(p_destination_city),trim(p_destination_area),nullif(trim(p_destination_address),''),p_destination_latitude,p_destination_longitude,
  nullif(trim(p_notes),''),v_tariff.id,v_price
 ) returning id into v_id;
 return v_id;
end; $$;

create or replace function public.list_available_restaurant_courier_requests()
returns table(request_id uuid,restaurant_name text,title text,pickup_address text,pickup_latitude double precision,
 pickup_longitude double precision,destination_city text,destination_area text,destination_address text,
 has_destination_pin boolean,initial_price_egp numeric,distance_to_pickup_km numeric,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();v_lat double precision;v_lng double precision;
begin
 if v_user is null or not exists(select 1 from public.platform_courier_profiles p
  join public.platform_courier_presence pr on pr.user_id=p.user_id
  where p.user_id=v_user and p.approval_status='approved' and pr.is_available
   and pr.last_seen_at>now()-interval '3 minutes' and pr.current_latitude is not null and pr.current_longitude is not null) then
  raise exception 'Approved available courier with fresh GPS is required' using errcode='42501';
 end if;
 select pr.current_latitude,pr.current_longitude into v_lat,v_lng
  from public.platform_courier_presence pr where pr.user_id=v_user;
 return query
 select r.id,o.name,r.title,r.pickup_address,r.pickup_latitude,r.pickup_longitude,
  r.destination_city,r.destination_area,r.destination_address,(r.destination_latitude is not null),
  r.initial_price_egp,
  round((6371*2*asin(sqrt(least(1,
   power(sin(radians(r.pickup_latitude-v_lat)/2),2)+cos(radians(v_lat))*cos(radians(r.pickup_latitude))*power(sin(radians(r.pickup_longitude-v_lng)/2),2)
  ))))::numeric,2),r.created_at
 from public.restaurant_courier_requests r
 join public.organizations o on o.id=r.restaurant_organization_id
 where r.status='open'
  and exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user
   and exists(select 1 from unnest(p.service_areas) a where private.normalize_maaref_city(a)=private.normalize_maaref_city(r.destination_city)
    or private.normalize_maaref_city(a) like '%'||private.normalize_maaref_city(r.destination_city)||'%'
    or private.normalize_maaref_city(r.destination_city) like '%'||private.normalize_maaref_city(a)||'%'))
  and not exists(select 1 from public.restaurant_courier_price_offers f where f.request_id=r.id and f.courier_user_id=v_user and f.status in ('pending','accepted'))
 order by
  (6371*2*asin(sqrt(least(1,power(sin(radians(r.pickup_latitude-v_lat)/2),2)+cos(radians(v_lat))*cos(radians(r.pickup_latitude))*power(sin(radians(r.pickup_longitude-v_lng)/2),2))))),
  r.created_at
 limit 50;
end; $$;

create or replace function public.counter_restaurant_courier_price(
 p_request_id uuid,p_proposed_price_egp numeric,p_reason text
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
 if auth.uid() is null or not exists(select 1 from public.platform_courier_profiles p
  join public.platform_courier_presence pr on pr.user_id=p.user_id
  where p.user_id=auth.uid() and p.approval_status='approved' and pr.is_available
   and pr.last_seen_at>now()-interval '3 minutes') then
  raise exception 'Approved available courier with fresh GPS is required' using errcode='42501';
 end if;
 if p_proposed_price_egp is null or p_proposed_price_egp<=0 or nullif(trim(p_reason),'') is null then
  raise exception 'A positive counter-price and reason are required'; end if;
 perform 1 from public.restaurant_courier_requests where id=p_request_id and status='open' for update;
 if not found then raise exception 'This request is no longer open for price offers'; end if;
 insert into public.restaurant_courier_price_offers(request_id,courier_user_id,proposed_price_egp,reason)
 values(p_request_id,auth.uid(),p_proposed_price_egp,trim(p_reason)) returning id into v_id;
 update public.restaurant_courier_requests set status='price_countered',updated_at=now() where id=p_request_id;
 return v_id;
end; $$;

create or replace function public.list_restaurant_standalone_courier_requests(p_restaurant_organization_id uuid)
returns table(request_id uuid,title text,destination_city text,destination_area text,destination_address text,
 has_destination_pin boolean,initial_price_egp numeric,status text,selected_courier_user_id uuid,
 agreed_price_egp numeric,offer_id uuid,courier_user_id uuid,counter_price_egp numeric,counter_reason text,offer_status text,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required' using errcode='42501'; end if;
 return query
 select r.id,r.title,r.destination_city,r.destination_area,r.destination_address,
  (r.destination_latitude is not null),r.initial_price_egp,r.status,r.selected_courier_user_id,r.agreed_price_egp,
  f.id,f.courier_user_id,f.proposed_price_egp,f.reason,f.status,r.created_at
 from public.restaurant_courier_requests r left join public.restaurant_courier_price_offers f
  on f.request_id=r.id and f.status in ('pending','accepted','rejected')
 where r.restaurant_organization_id=p_restaurant_organization_id
 order by r.created_at desc,f.created_at desc;
end; $$;

create or replace function public.decide_restaurant_courier_counter_price(
 p_request_id uuid,p_offer_id uuid,p_decision text
) returns text language plpgsql security definer set search_path=''
as $$
declare v_offer public.restaurant_courier_price_offers%rowtype;v_restaurant uuid;
begin
 if p_decision not in ('accepted','rejected') then raise exception 'Decision must be accepted or rejected'; end if;
 select restaurant_organization_id into v_restaurant from public.restaurant_courier_requests
  where id=p_request_id for update;
 if v_restaurant is null or not private.has_org_role(v_restaurant,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required' using errcode='42501'; end if;
 select * into v_offer from public.restaurant_courier_price_offers
  where id=p_offer_id and request_id=p_request_id and status='pending' for update;
 if v_offer.id is null then raise exception 'Counter-price is no longer pending'; end if;
 if p_decision='accepted' then
  update public.restaurant_courier_price_offers set status='accepted',decided_at=now() where id=v_offer.id;
  update public.restaurant_courier_price_offers set status='superseded',decided_at=now()
   where request_id=p_request_id and id<>v_offer.id and status='pending';
  update public.restaurant_courier_requests set status='accepted',selected_courier_user_id=v_offer.courier_user_id,
   agreed_price_egp=v_offer.proposed_price_egp,accepted_offer_id=v_offer.id,accepted_at=now(),updated_at=now()
   where id=p_request_id;
  return 'accepted';
 end if;
 update public.restaurant_courier_price_offers set status='rejected',decided_at=now() where id=v_offer.id;
 update public.restaurant_courier_requests set status='open',updated_at=now() where id=p_request_id
  and not exists(select 1 from public.restaurant_courier_price_offers f where f.request_id=p_request_id and f.status='pending');
 return 'rejected';
end; $$;

create or replace function public.list_my_restaurant_courier_negotiations()
returns table(request_id uuid,title text,pickup_address text,destination_city text,destination_area text,
 destination_address text,initial_price_egp numeric,agreed_price_egp numeric,status text,created_at timestamptz)
language sql stable security definer set search_path=''
as $$
 select r.id,r.title,r.pickup_address,r.destination_city,r.destination_area,r.destination_address,
  r.initial_price_egp,r.agreed_price_egp,r.status,r.created_at
 from public.restaurant_courier_requests r
 where r.selected_courier_user_id=auth.uid()
   or exists(select 1 from public.restaurant_courier_price_offers f where f.request_id=r.id and f.courier_user_id=auth.uid())
 order by r.created_at desc limit 100;
$$;

revoke all on function public.save_restaurant_courier_area_tariff(text,text,numeric) from public,anon;
revoke all on function public.create_restaurant_standalone_courier_request(uuid,text,text,text,text,double precision,double precision,numeric,text) from public,anon;
revoke all on function public.list_available_restaurant_courier_requests() from public,anon;
revoke all on function public.counter_restaurant_courier_price(uuid,numeric,text) from public,anon;
revoke all on function public.list_restaurant_standalone_courier_requests(uuid) from public,anon;
revoke all on function public.decide_restaurant_courier_counter_price(uuid,uuid,text) from public,anon;
revoke all on function public.list_my_restaurant_courier_negotiations() from public,anon;
grant execute on function public.save_restaurant_courier_area_tariff(text,text,numeric) to authenticated;
grant execute on function public.create_restaurant_standalone_courier_request(uuid,text,text,text,text,double precision,double precision,numeric,text) to authenticated;
grant execute on function public.list_available_restaurant_courier_requests() to authenticated;
grant execute on function public.counter_restaurant_courier_price(uuid,numeric,text) to authenticated;
grant execute on function public.list_restaurant_standalone_courier_requests(uuid) to authenticated;
grant execute on function public.decide_restaurant_courier_counter_price(uuid,uuid,text) to authenticated;
grant execute on function public.list_my_restaurant_courier_negotiations() to authenticated;


-- A courier assignment is created atomically only after restaurant approval.
create table if not exists public.restaurant_courier_assignments (
 id uuid primary key default gen_random_uuid(),
 request_id uuid not null unique references public.restaurant_courier_requests(id) on delete cascade,
 courier_user_id uuid not null references auth.users(id) on delete restrict,
 status text not null default 'assigned'
  check(status in ('assigned','heading_to_pickup','picked_up','heading_to_destination','delivered','cancelled','failed')),
 assigned_at timestamptz not null default now(),
 heading_to_pickup_at timestamptz,
 picked_up_at timestamptz,
 heading_to_destination_at timestamptz,
 delivered_at timestamptz,
 updated_at timestamptz not null default now()
);
create index if not exists restaurant_courier_assignments_courier_idx
 on public.restaurant_courier_assignments(courier_user_id,status,assigned_at desc);
alter table public.restaurant_courier_assignments enable row level security;
revoke all on public.restaurant_courier_assignments from public,anon,authenticated;

create or replace function public.decide_restaurant_courier_counter_price(
 p_request_id uuid,p_offer_id uuid,p_decision text
) returns text language plpgsql security definer set search_path=''
as $$
declare v_offer public.restaurant_courier_price_offers%rowtype;v_restaurant uuid;
begin
 if p_decision not in ('accepted','rejected') then raise exception 'Decision must be accepted or rejected'; end if;
 select restaurant_organization_id into v_restaurant from public.restaurant_courier_requests
  where id=p_request_id for update;
 if v_restaurant is null or not private.has_org_role(v_restaurant,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required' using errcode='42501'; end if;
 select * into v_offer from public.restaurant_courier_price_offers
  where id=p_offer_id and request_id=p_request_id and status='pending' for update;
 if v_offer.id is null then raise exception 'Counter-price is no longer pending'; end if;
 if p_decision='accepted' then
  update public.restaurant_courier_price_offers set status='accepted',decided_at=now() where id=v_offer.id;
  update public.restaurant_courier_price_offers set status='superseded',decided_at=now()
   where request_id=p_request_id and id<>v_offer.id and status='pending';
  update public.restaurant_courier_requests set status='accepted',selected_courier_user_id=v_offer.courier_user_id,
   agreed_price_egp=v_offer.proposed_price_egp,accepted_offer_id=v_offer.id,accepted_at=now(),updated_at=now()
   where id=p_request_id;
  insert into public.restaurant_courier_assignments(request_id,courier_user_id,status)
   values(p_request_id,v_offer.courier_user_id,'assigned')
   on conflict(request_id) do update set courier_user_id=excluded.courier_user_id,status='assigned',
    assigned_at=now(),heading_to_pickup_at=null,picked_up_at=null,heading_to_destination_at=null,delivered_at=null,updated_at=now();
  return 'accepted_and_assigned';
 end if;
 update public.restaurant_courier_price_offers set status='rejected',decided_at=now() where id=v_offer.id;
 update public.restaurant_courier_requests set status='open',updated_at=now() where id=p_request_id
  and not exists(select 1 from public.restaurant_courier_price_offers f where f.request_id=p_request_id and f.status='pending');
 return 'rejected';
end; $$;

create or replace function public.list_my_restaurant_courier_assignments()
returns table(assignment_id uuid,request_id uuid,title text,pickup_address text,pickup_latitude double precision,
 pickup_longitude double precision,destination_city text,destination_area text,destination_address text,
 destination_latitude double precision,destination_longitude double precision,agreed_price_egp numeric,
 assignment_status text,assigned_at timestamptz)
language sql stable security definer set search_path=''
as $$
 select a.id,r.id,r.title,r.pickup_address,r.pickup_latitude,r.pickup_longitude,
  r.destination_city,r.destination_area,r.destination_address,r.destination_latitude,r.destination_longitude,
  r.agreed_price_egp,a.status,a.assigned_at
 from public.restaurant_courier_assignments a
 join public.restaurant_courier_requests r on r.id=a.request_id
 where a.courier_user_id=auth.uid()
 order by a.assigned_at desc limit 100;
$$;

create or replace function public.update_my_restaurant_courier_assignment(
 p_assignment_id uuid,p_next_status text
) returns text language plpgsql security definer set search_path=''
as $$
declare v_assignment public.restaurant_courier_assignments%rowtype;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select * into v_assignment from public.restaurant_courier_assignments
  where id=p_assignment_id and courier_user_id=auth.uid() for update;
 if v_assignment.id is null then raise exception 'Assignment not found' using errcode='42501'; end if;
 if (v_assignment.status='assigned' and p_next_status='heading_to_pickup') then
  update public.restaurant_courier_assignments set status=p_next_status,heading_to_pickup_at=now(),updated_at=now() where id=p_assignment_id;
 elsif (v_assignment.status='heading_to_pickup' and p_next_status='picked_up') then
  update public.restaurant_courier_assignments set status=p_next_status,picked_up_at=now(),updated_at=now() where id=p_assignment_id;
 elsif (v_assignment.status='picked_up' and p_next_status='heading_to_destination') then
  update public.restaurant_courier_assignments set status=p_next_status,heading_to_destination_at=now(),updated_at=now() where id=p_assignment_id;
 elsif (v_assignment.status='heading_to_destination' and p_next_status='delivered') then
  update public.restaurant_courier_assignments set status=p_next_status,delivered_at=now(),updated_at=now() where id=p_assignment_id;
 else raise exception 'Invalid assignment status transition'; end if;
 if p_next_status='delivered' then
  update public.restaurant_courier_requests set status='completed',updated_at=now() where id=v_assignment.request_id;
 end if;
 return p_next_status;
end; $$;

revoke all on function public.list_my_restaurant_courier_assignments() from public,anon;
revoke all on function public.update_my_restaurant_courier_assignment(uuid,text) from public,anon;
grant execute on function public.list_my_restaurant_courier_assignments() to authenticated;
grant execute on function public.update_my_restaurant_courier_assignment(uuid,text) to authenticated;


-- Standalone pickup data is passed from the restaurant's saved pickup-location RPC.
-- The legacy overload attempted to read delivery_request_pickup_locations, whose
-- delivery_request_id is a required FK and therefore cannot represent a standalone request.
drop function if exists public.create_restaurant_standalone_courier_request(uuid,text,text,text,text,double precision,double precision,numeric,text);
create or replace function public.create_restaurant_standalone_courier_request(
 p_restaurant_organization_id uuid,p_title text,p_destination_city text,p_destination_area text,
 p_destination_address text default null,p_destination_latitude double precision default null,
 p_destination_longitude double precision default null,p_initial_price_egp numeric default null,
 p_notes text default null,p_pickup_address text default null,
 p_pickup_latitude double precision default null,p_pickup_longitude double precision default null
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_tariff public.restaurant_courier_area_tariffs%rowtype;v_id uuid;v_price numeric;
begin
 if auth.uid() is null or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
  or not exists(select 1 from public.organizations where id=p_restaurant_organization_id and account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 if nullif(trim(p_title),'') is null or nullif(trim(p_destination_city),'') is null or nullif(trim(p_destination_area),'') is null then
  raise exception 'Delivery title, destination city and area are required'; end if;
 if nullif(trim(p_pickup_address),'') is null or p_pickup_latitude is null or p_pickup_longitude is null
  or p_pickup_latitude not between -90 and 90 or p_pickup_longitude not between -180 and 180 then
  raise exception 'A saved and accurate restaurant pickup location is required'; end if;
 if (p_destination_latitude is null) <> (p_destination_longitude is null)
  or p_destination_latitude is not null and (p_destination_latitude not between -90 and 90 or p_destination_longitude not between -180 and 180) then
  raise exception 'Destination GPS pin is invalid'; end if;
 select * into v_tariff from public.restaurant_courier_area_tariffs
  where is_active and lower(trim(destination_city))=lower(trim(p_destination_city))
   and lower(trim(destination_area))=lower(trim(p_destination_area))
  order by updated_at desc limit 1;
 if v_tariff.id is null then raise exception 'No active tariff is configured for this destination area'; end if;
 v_price:=coalesce(p_initial_price_egp,v_tariff.base_fee_egp);
 if v_price<=0 then raise exception 'Initial delivery price must be positive'; end if;
 insert into public.restaurant_courier_requests(
  restaurant_organization_id,created_by,title,pickup_address,pickup_latitude,pickup_longitude,
  destination_city,destination_area,destination_address,destination_latitude,destination_longitude,
  notes,tariff_id,initial_price_egp
 ) values(
  p_restaurant_organization_id,auth.uid(),trim(p_title),trim(p_pickup_address),p_pickup_latitude,p_pickup_longitude,
  trim(p_destination_city),trim(p_destination_area),nullif(trim(p_destination_address),''),p_destination_latitude,p_destination_longitude,
  nullif(trim(p_notes),''),v_tariff.id,v_price
 ) returning id into v_id;
 return v_id;
end; $$;
revoke all on function public.create_restaurant_standalone_courier_request(uuid,text,text,text,text,double precision,double precision,numeric,text,text,double precision,double precision) from public,anon;
grant execute on function public.create_restaurant_standalone_courier_request(uuid,text,text,text,text,double precision,double precision,numeric,text,text,double precision,double precision) to authenticated;


-- Revalidate courier eligibility and destination-area coverage at offer time.
create or replace function public.counter_restaurant_courier_price(
 p_request_id uuid,p_proposed_price_egp numeric,p_reason text
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;v_city text;v_lat double precision;v_lng double precision;
begin
 if auth.uid() is null or not exists(select 1 from public.platform_courier_profiles p
  join public.platform_courier_presence pr on pr.user_id=p.user_id
  where p.user_id=auth.uid() and p.approval_status='approved' and pr.is_available
   and pr.location_permission='granted' and pr.last_seen_at>now()-interval '3 minutes'
   and pr.current_latitude is not null and pr.current_longitude is not null) then
  raise exception 'Approved available courier with fresh GPS is required' using errcode='42501';
 end if;
 if p_proposed_price_egp is null or p_proposed_price_egp<=0 or nullif(trim(p_reason),'') is null then
  raise exception 'A positive counter-price and reason are required'; end if;
 select destination_city into v_city from public.restaurant_courier_requests
  where id=p_request_id and status='open' for update;
 if v_city is null then raise exception 'This request is no longer open for price offers'; end if;
 if not exists(select 1 from public.platform_courier_profiles p where p.user_id=auth.uid()
  and exists(select 1 from unnest(p.service_areas) a where
   private.normalize_maaref_city(a)=private.normalize_maaref_city(v_city)
   or private.normalize_maaref_city(a) like '%'||private.normalize_maaref_city(v_city)||'%'
   or private.normalize_maaref_city(v_city) like '%'||private.normalize_maaref_city(a)||'%')) then
  raise exception 'This destination is outside your approved service areas' using errcode='42501';
 end if;
 insert into public.restaurant_courier_price_offers(request_id,courier_user_id,proposed_price_egp,reason)
 values(p_request_id,auth.uid(),p_proposed_price_egp,trim(p_reason)) returning id into v_id;
 update public.restaurant_courier_requests set status='price_countered',updated_at=now() where id=p_request_id;
 return v_id;
end; $$;

create or replace function public.decide_restaurant_courier_counter_price(
 p_request_id uuid,p_offer_id uuid,p_decision text
) returns text language plpgsql security definer set search_path=''
as $$
declare v_offer public.restaurant_courier_price_offers%rowtype;v_restaurant uuid;
begin
 if p_decision not in ('accepted','rejected') then raise exception 'Decision must be accepted or rejected'; end if;
 select restaurant_organization_id into v_restaurant from public.restaurant_courier_requests
  where id=p_request_id for update;
 if v_restaurant is null or not private.has_org_role(v_restaurant,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required' using errcode='42501'; end if;
 select * into v_offer from public.restaurant_courier_price_offers
  where id=p_offer_id and request_id=p_request_id and status='pending' for update;
 if v_offer.id is null then raise exception 'Counter-price is no longer pending'; end if;
 if p_decision='accepted' then
  if not exists(select 1 from public.platform_courier_profiles p
   join public.platform_courier_presence pr on pr.user_id=p.user_id
   where p.user_id=v_offer.courier_user_id and p.approval_status='approved'
    and pr.is_available and pr.location_permission='granted'
    and pr.last_seen_at>now()-interval '3 minutes') then
   raise exception 'Courier is no longer approved and available. Reject this offer and wait for another courier.'; end if;
  update public.restaurant_courier_price_offers set status='accepted',decided_at=now() where id=v_offer.id;
  update public.restaurant_courier_price_offers set status='superseded',decided_at=now()
   where request_id=p_request_id and id<>v_offer.id and status='pending';
  update public.restaurant_courier_requests set status='accepted',selected_courier_user_id=v_offer.courier_user_id,
   agreed_price_egp=v_offer.proposed_price_egp,accepted_offer_id=v_offer.id,accepted_at=now(),updated_at=now()
   where id=p_request_id;
  insert into public.restaurant_courier_assignments(request_id,courier_user_id,status)
   values(p_request_id,v_offer.courier_user_id,'assigned')
   on conflict(request_id) do update set courier_user_id=excluded.courier_user_id,status='assigned',
    assigned_at=now(),heading_to_pickup_at=null,picked_up_at=null,heading_to_destination_at=null,delivered_at=null,updated_at=now();
  return 'accepted_and_assigned';
 end if;
 update public.restaurant_courier_price_offers set status='rejected',decided_at=now() where id=v_offer.id;
 update public.restaurant_courier_requests set status='open',updated_at=now() where id=p_request_id
  and not exists(select 1 from public.restaurant_courier_price_offers f where f.request_id=p_request_id and f.status='pending');
 return 'rejected';
end; $$;


-- Final hardening: require granted GPS permission in the offer feed, prevent
-- duplicate live offers from one courier, and revalidate service-area scope
-- plus platform-courier eligibility at the restaurant's acceptance boundary.
create unique index if not exists restaurant_courier_one_live_offer_per_courier_uidx
 on public.restaurant_courier_price_offers(request_id,courier_user_id)
 where status in ('pending','accepted');

create or replace function public.list_available_restaurant_courier_requests()
returns table(request_id uuid,restaurant_name text,title text,pickup_address text,pickup_latitude double precision,
 pickup_longitude double precision,destination_city text,destination_area text,destination_address text,
 has_destination_pin boolean,initial_price_egp numeric,distance_to_pickup_km numeric,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();v_lat double precision;v_lng double precision;
begin
 if v_user is null or not exists(select 1 from public.platform_courier_profiles p
  join public.platform_courier_presence pr on pr.user_id=p.user_id
  where p.user_id=v_user and p.approval_status='approved' and pr.is_available
   and pr.location_permission='granted' and pr.last_seen_at>now()-interval '3 minutes'
   and pr.current_latitude is not null and pr.current_longitude is not null) then
  raise exception 'Approved available courier with fresh GPS permission is required' using errcode='42501';
 end if;
 select pr.current_latitude,pr.current_longitude into v_lat,v_lng
  from public.platform_courier_presence pr where pr.user_id=v_user;
 return query
 select r.id,o.name,r.title,r.pickup_address,r.pickup_latitude,r.pickup_longitude,
  r.destination_city,r.destination_area,r.destination_address,(r.destination_latitude is not null),
  r.initial_price_egp,
  round((6371*2*asin(sqrt(least(1,
   power(sin(radians(r.pickup_latitude-v_lat)/2),2)+cos(radians(v_lat))*cos(radians(r.pickup_latitude))*power(sin(radians(r.pickup_longitude-v_lng)/2),2)
  ))))::numeric,2),r.created_at
 from public.restaurant_courier_requests r
 join public.organizations o on o.id=r.restaurant_organization_id
 where r.status='open'
  and exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user
   and cardinality(coalesce(p.service_areas,'{}'::text[]))>0
   and exists(select 1 from unnest(p.service_areas) a where private.normalize_maaref_city(a)=private.normalize_maaref_city(r.destination_city)
    or private.normalize_maaref_city(a) like '%'||private.normalize_maaref_city(r.destination_city)||'%'
    or private.normalize_maaref_city(r.destination_city) like '%'||private.normalize_maaref_city(a)||'%'))
  and not exists(select 1 from public.memberships m join public.organizations co on co.id=m.organization_id
   where m.user_id=v_user and m.member_role='staff' and co.account_type='delivery_company')
  and not exists(select 1 from public.restaurant_courier_price_offers f where f.request_id=r.id and f.courier_user_id=v_user and f.status in ('pending','accepted'))
 order by
  (6371*2*asin(sqrt(least(1,power(sin(radians(r.pickup_latitude-v_lat)/2),2)+cos(radians(v_lat))*cos(radians(r.pickup_latitude))*power(sin(radians(r.pickup_longitude-v_lng)/2),2))))),
  r.created_at
 limit 50;
end; $$;

create or replace function public.decide_restaurant_courier_counter_price(
 p_request_id uuid,p_offer_id uuid,p_decision text
) returns text language plpgsql security definer set search_path=''
as $$
declare v_offer public.restaurant_courier_price_offers%rowtype;v_restaurant uuid;v_city text;
begin
 if p_decision not in ('accepted','rejected') then raise exception 'Decision must be accepted or rejected'; end if;
 select restaurant_organization_id,destination_city into v_restaurant,v_city
  from public.restaurant_courier_requests where id=p_request_id for update;
 if v_restaurant is null or not private.has_org_role(v_restaurant,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required' using errcode='42501'; end if;
 select * into v_offer from public.restaurant_courier_price_offers
  where id=p_offer_id and request_id=p_request_id and status='pending' for update;
 if v_offer.id is null then raise exception 'Counter-price is no longer pending'; end if;
 if p_decision='accepted' then
  if not exists(select 1 from public.platform_courier_profiles p
   join public.platform_courier_presence pr on pr.user_id=p.user_id
   where p.user_id=v_offer.courier_user_id and p.approval_status='approved'
    and cardinality(coalesce(p.service_areas,'{}'::text[]))>0
    and pr.is_available and pr.location_permission='granted'
    and pr.last_seen_at>now()-interval '3 minutes'
    and pr.current_latitude is not null and pr.current_longitude is not null
    and exists(select 1 from unnest(p.service_areas) a where
     private.normalize_maaref_city(a)=private.normalize_maaref_city(v_city)
     or private.normalize_maaref_city(a) like '%'||private.normalize_maaref_city(v_city)||'%'
     or private.normalize_maaref_city(v_city) like '%'||private.normalize_maaref_city(a)||'%')
    and not exists(select 1 from public.memberships m join public.organizations co on co.id=m.organization_id
     where m.user_id=p.user_id and m.member_role='staff' and co.account_type='delivery_company')) then
   raise exception 'Courier eligibility, fresh GPS or service-area coverage has changed. Reject this offer and wait for another courier.'; end if;
  update public.restaurant_courier_price_offers set status='accepted',decided_at=now() where id=v_offer.id;
  update public.restaurant_courier_price_offers set status='superseded',decided_at=now()
   where request_id=p_request_id and id<>v_offer.id and status='pending';
  update public.restaurant_courier_requests set status='accepted',selected_courier_user_id=v_offer.courier_user_id,
   agreed_price_egp=v_offer.proposed_price_egp,accepted_offer_id=v_offer.id,accepted_at=now(),updated_at=now()
   where id=p_request_id;
  insert into public.restaurant_courier_assignments(request_id,courier_user_id,status)
   values(p_request_id,v_offer.courier_user_id,'assigned')
   on conflict(request_id) do update set courier_user_id=excluded.courier_user_id,status='assigned',
    assigned_at=now(),heading_to_pickup_at=null,picked_up_at=null,heading_to_destination_at=null,delivered_at=null,updated_at=now();
  return 'accepted_and_assigned';
 end if;
 update public.restaurant_courier_price_offers set status='rejected',decided_at=now() where id=v_offer.id;
 update public.restaurant_courier_requests set status='open',updated_at=now() where id=p_request_id
  and not exists(select 1 from public.restaurant_courier_price_offers f where f.request_id=p_request_id and f.status='pending');
 return 'rejected';
end; $$;


-- A destination pin removes the fixed-area tariff requirement. In that case
-- the restaurant must supply an initial price unless an area tariff exists.
create or replace function public.create_restaurant_standalone_courier_request(
 p_restaurant_organization_id uuid,p_title text,p_destination_city text,p_destination_area text,
 p_destination_address text default null,p_destination_latitude double precision default null,
 p_destination_longitude double precision default null,p_initial_price_egp numeric default null,
 p_notes text default null,p_pickup_address text default null,
 p_pickup_latitude double precision default null,p_pickup_longitude double precision default null
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_tariff public.restaurant_courier_area_tariffs%rowtype;
 v_pickup public.restaurant_pickup_locations%rowtype;v_id uuid;v_price numeric;
begin
 if auth.uid() is null or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
  or not exists(select 1 from public.organizations where id=p_restaurant_organization_id and account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 if nullif(trim(p_title),'') is null or nullif(trim(p_destination_city),'') is null or nullif(trim(p_destination_area),'') is null then
  raise exception 'Delivery title, destination city and area are required'; end if;
 if (p_destination_latitude is null) <> (p_destination_longitude is null)
  or p_destination_latitude is not null and (p_destination_latitude not between -90 and 90 or p_destination_longitude not between -180 and 180) then
  raise exception 'Destination GPS pin is invalid'; end if;
 -- Never trust pickup coordinates supplied by the browser. Read the restaurant's
 -- persisted, manager-approved pickup location as the authoritative source.
 select * into v_pickup from public.restaurant_pickup_locations
  where restaurant_organization_id=p_restaurant_organization_id;
 if v_pickup.restaurant_organization_id is null or v_pickup.gps_accuracy_m>100 then
  raise exception 'Save an accurate restaurant pickup GPS location before requesting a courier'; end if;
 select * into v_tariff from public.restaurant_courier_area_tariffs
  where is_active and lower(trim(destination_city))=lower(trim(p_destination_city))
   and lower(trim(destination_area))=lower(trim(p_destination_area))
  order by updated_at desc limit 1;
 if p_destination_latitude is null and v_tariff.id is null then
  raise exception 'No active tariff is configured for this destination area'; end if;
 v_price:=coalesce(p_initial_price_egp,v_tariff.base_fee_egp);
 if v_price is null or v_price<=0 then
  raise exception 'Enter a positive initial price when no destination tariff is configured'; end if;
 insert into public.restaurant_courier_requests(
  restaurant_organization_id,created_by,title,pickup_address,pickup_latitude,pickup_longitude,
  destination_city,destination_area,destination_address,destination_latitude,destination_longitude,
  notes,tariff_id,initial_price_egp
 ) values(
  p_restaurant_organization_id,auth.uid(),trim(p_title),v_pickup.pickup_address,v_pickup.pickup_latitude,v_pickup.pickup_longitude,
  trim(p_destination_city),trim(p_destination_area),nullif(trim(p_destination_address),''),p_destination_latitude,p_destination_longitude,
  nullif(trim(p_notes),''),v_tariff.id,v_price
 ) returning id into v_id;
 return v_id;
end; $$;;


-- Share the existing platform courier workload ceiling with standalone
-- restaurant assignments. A courier may hold at most two active tasks total,
-- and only one unaccepted offer at a time across dispatch lanes.
create or replace function public.counter_restaurant_courier_price(
 p_request_id uuid,p_proposed_price_egp numeric,p_reason text
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;v_active integer;v_presence public.platform_courier_presence%rowtype;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_proposed_price_egp is null or p_proposed_price_egp<=0 or nullif(trim(p_reason),'') is null then
  raise exception 'A positive counter-price and reason are required'; end if;
 -- Lock the profile row, matching the platform dispatcher lock, to serialize
 -- acceptance/dispatch decisions for this courier.
 perform 1 from public.platform_courier_profiles p
  where p.user_id=auth.uid() and p.approval_status='approved' for update;
 if not found then raise exception 'Approved platform courier profile is required' using errcode='42501'; end if;
 select * into v_presence from public.platform_courier_presence pr
  where pr.user_id=auth.uid() for update;
 if v_presence.user_id is null or not v_presence.is_available or v_presence.location_permission<>'granted'
  or v_presence.last_seen_at<=now()-interval '3 minutes'
  or v_presence.current_latitude is null or v_presence.current_longitude is null then
  raise exception 'Available courier with fresh granted GPS is required' using errcode='42501'; end if;
 if not public.is_platform_courier_scheduled_now(auth.uid())
  or exists(select 1 from public.platform_courier_leave_requests l where l.courier_user_id=auth.uid()
   and l.status='approved' and l.starts_at<=now() and l.ends_at>now()) then
  raise exception 'Courier is outside the approved work schedule or on approved leave'; end if;
 if exists(select 1 from public.platform_delivery_assignments a
  where a.courier_user_id=auth.uid() and a.status='offered')
  or exists(select 1 from public.restaurant_courier_price_offers f
  where f.courier_user_id=auth.uid() and f.status='pending') then
  raise exception 'Resolve your existing courier offer before making another offer'; end if;
 select
  (select count(*) from public.platform_delivery_assignments a where a.courier_user_id=auth.uid()
    and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))
  +(select count(*) from public.restaurant_courier_assignments a where a.courier_user_id=auth.uid()
    and a.status in ('assigned','heading_to_pickup','picked_up','heading_to_destination'))
 into v_active;
 if v_active>=2 then raise exception 'Your active delivery capacity is full'; end if;
 perform 1 from public.restaurant_courier_requests r where r.id=p_request_id and r.status in ('open','price_countered') for update;
 if not found then raise exception 'This request is no longer open for price offers'; end if;
 if not exists(select 1 from public.restaurant_courier_requests r
  join public.platform_courier_profiles p on p.user_id=auth.uid()
  where r.id=p_request_id and cardinality(coalesce(p.service_areas,'{}'::text[]))>0
   and exists(select 1 from unnest(p.service_areas) a where
    private.normalize_maaref_city(a)=private.normalize_maaref_city(r.destination_city)
    or private.normalize_maaref_city(a) like '%'||private.normalize_maaref_city(r.destination_city)||'%'
    or private.normalize_maaref_city(r.destination_city) like '%'||private.normalize_maaref_city(a)||'%')) then
  raise exception 'This request is outside your service area'; end if;
 insert into public.restaurant_courier_price_offers(request_id,courier_user_id,proposed_price_egp,reason)
 values(p_request_id,auth.uid(),p_proposed_price_egp,trim(p_reason)) returning id into v_id;
 update public.restaurant_courier_requests set status='price_countered',updated_at=now() where id=p_request_id;
 return v_id;
end; $$;

create or replace function public.decide_restaurant_courier_counter_price(
 p_request_id uuid,p_offer_id uuid,p_decision text
) returns text language plpgsql security definer set search_path=''
as $$
declare v_offer public.restaurant_courier_price_offers%rowtype;v_restaurant uuid;v_city text;
 v_active integer;v_presence public.platform_courier_presence%rowtype;
begin
 if p_decision not in ('accepted','rejected') then raise exception 'Decision must be accepted or rejected'; end if;
 select restaurant_organization_id,destination_city into v_restaurant,v_city
  from public.restaurant_courier_requests where id=p_request_id for update;
 if v_restaurant is null or not private.has_org_role(v_restaurant,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required' using errcode='42501'; end if;
 select * into v_offer from public.restaurant_courier_price_offers
  where id=p_offer_id and request_id=p_request_id and status='pending' for update;
 if v_offer.id is null then raise exception 'Counter-price is no longer pending'; end if;
 if p_decision='accepted' then
  perform 1 from public.platform_courier_profiles p where p.user_id=v_offer.courier_user_id
   and p.approval_status='approved' for update;
  if not found then raise exception 'Courier is no longer approved'; end if;
  select * into v_presence from public.platform_courier_presence pr
   where pr.user_id=v_offer.courier_user_id for update;
  if v_presence.user_id is null or not v_presence.is_available or v_presence.location_permission<>'granted'
   or v_presence.last_seen_at<=now()-interval '3 minutes'
   or v_presence.current_latitude is null or v_presence.current_longitude is null then
   raise exception 'Courier is no longer available with fresh granted GPS'; end if;
  if not public.is_platform_courier_scheduled_now(v_offer.courier_user_id)
   or exists(select 1 from public.platform_courier_leave_requests l where l.courier_user_id=v_offer.courier_user_id
    and l.status='approved' and l.starts_at<=now() and l.ends_at>now()) then
   raise exception 'Courier is outside the approved work schedule or on approved leave'; end if;
  if not exists(select 1 from public.platform_courier_profiles p where p.user_id=v_offer.courier_user_id
   and cardinality(coalesce(p.service_areas,'{}'::text[]))>0
   and exists(select 1 from unnest(p.service_areas) a where
    private.normalize_maaref_city(a)=private.normalize_maaref_city(v_city)
    or private.normalize_maaref_city(a) like '%'||private.normalize_maaref_city(v_city)||'%'
    or private.normalize_maaref_city(v_city) like '%'||private.normalize_maaref_city(a)||'%')) then
   raise exception 'Courier no longer covers the destination service area'; end if;
  if exists(select 1 from public.platform_delivery_assignments a
   where a.courier_user_id=v_offer.courier_user_id and a.status='offered')
   or exists(select 1 from public.restaurant_courier_price_offers f
   where f.courier_user_id=v_offer.courier_user_id and f.status='pending' and f.id<>v_offer.id) then
   raise exception 'Courier has another pending offer and cannot be assigned'; end if;
  select
   (select count(*) from public.platform_delivery_assignments a where a.courier_user_id=v_offer.courier_user_id
    and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))
   +(select count(*) from public.restaurant_courier_assignments a where a.courier_user_id=v_offer.courier_user_id
    and a.status in ('assigned','heading_to_pickup','picked_up','heading_to_destination'))
  into v_active;
  if v_active>=2 then raise exception 'Courier active delivery capacity is full'; end if;
  update public.restaurant_courier_price_offers set status='accepted',decided_at=now() where id=v_offer.id;
  update public.restaurant_courier_price_offers set status='superseded',decided_at=now()
   where courier_user_id=v_offer.courier_user_id and status='pending';
  update public.restaurant_courier_requests r set status='open',updated_at=now()
   where r.status='price_countered' and r.id<>p_request_id
    and exists(select 1 from public.restaurant_courier_price_offers f where f.request_id=r.id
     and f.courier_user_id=v_offer.courier_user_id and f.status='superseded')
    and not exists(select 1 from public.restaurant_courier_price_offers f where f.request_id=r.id and f.status='pending');
  update public.restaurant_courier_price_offers set status='superseded',decided_at=now()
   where request_id=p_request_id and id<>v_offer.id and status='pending';
  update public.restaurant_courier_requests set status='accepted',selected_courier_user_id=v_offer.courier_user_id,
   agreed_price_egp=v_offer.proposed_price_egp,accepted_offer_id=v_offer.id,accepted_at=now(),updated_at=now()
   where id=p_request_id;
  insert into public.restaurant_courier_assignments(request_id,courier_user_id,status)
   values(p_request_id,v_offer.courier_user_id,'assigned')
   on conflict(request_id) do update set courier_user_id=excluded.courier_user_id,status='assigned',
    assigned_at=now(),heading_to_pickup_at=null,picked_up_at=null,heading_to_destination_at=null,delivered_at=null,updated_at=now();
  perform private.queue_maaref_notification(v_offer.courier_user_id,
   'restaurant-standalone-assignment:'||p_request_id::text,'delivery','تم إسناد مهمة توصيل مطعم إليك',
   'وافق المطعم على عرض سعرك. افتح بوابة المندوب لمراجعة نقطة الاستلام والوجهة وبدء المهمة.',
   'courier.html',jsonb_build_object('request_id',p_request_id,'assignment_id',
    (select a.id from public.restaurant_courier_assignments a where a.request_id=p_request_id)));
  update public.platform_courier_presence set is_available=(v_active+1<2),updated_at=now()
   where user_id=v_offer.courier_user_id;
  return 'accepted_and_assigned';
 end if;
 update public.restaurant_courier_price_offers set status='rejected',decided_at=now() where id=v_offer.id;
 update public.restaurant_courier_requests set status='open',updated_at=now() where id=p_request_id
  and not exists(select 1 from public.restaurant_courier_price_offers f where f.request_id=p_request_id and f.status='pending');
 return 'rejected';
end; $$;


-- Match the established platform courier schedule and approved-leave guards.
create or replace function public.list_available_restaurant_courier_requests()
returns table(request_id uuid,restaurant_name text,title text,pickup_address text,pickup_latitude double precision,
 pickup_longitude double precision,destination_city text,destination_area text,destination_address text,
 has_destination_pin boolean,initial_price_egp numeric,distance_to_pickup_km numeric,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();v_lat double precision;v_lng double precision;v_active integer;
begin
 if v_user is null or not exists(select 1 from public.platform_courier_profiles p
  join public.platform_courier_presence pr on pr.user_id=p.user_id
  where p.user_id=v_user and p.approval_status='approved' and pr.is_available
   and pr.location_permission='granted' and pr.last_seen_at>now()-interval '3 minutes'
   and pr.current_latitude is not null and pr.current_longitude is not null)
  or not public.is_platform_courier_scheduled_now(v_user)
  or exists(select 1 from public.platform_courier_leave_requests l where l.courier_user_id=v_user
   and l.status='approved' and l.starts_at<=now() and l.ends_at>now()) then
  raise exception 'Approved available courier with fresh GPS and eligible work schedule is required' using errcode='42501';
 end if;
 select pr.current_latitude,pr.current_longitude into v_lat,v_lng
  from public.platform_courier_presence pr where pr.user_id=v_user;
 select
  (select count(*) from public.platform_delivery_assignments a where a.courier_user_id=v_user
   and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))
  +(select count(*) from public.restaurant_courier_assignments a where a.courier_user_id=v_user
   and a.status in ('assigned','heading_to_pickup','picked_up','heading_to_destination'))
 into v_active;
 if v_active>=2 or exists(select 1 from public.platform_delivery_assignments a
  where a.courier_user_id=v_user and a.status='offered')
  or exists(select 1 from public.restaurant_courier_price_offers f where f.courier_user_id=v_user and f.status='pending') then
  return;
 end if;
 return query
 select r.id,o.name,r.title,r.pickup_address,r.pickup_latitude,r.pickup_longitude,
  r.destination_city,r.destination_area,r.destination_address,(r.destination_latitude is not null),
  r.initial_price_egp,
  round((6371*2*asin(sqrt(least(1,
   power(sin(radians(r.pickup_latitude-v_lat)/2),2)+cos(radians(v_lat))*cos(radians(r.pickup_latitude))*power(sin(radians(r.pickup_longitude-v_lng)/2),2)
  ))))::numeric,2),r.created_at
 from public.restaurant_courier_requests r
 join public.organizations o on o.id=r.restaurant_organization_id
 where r.status in ('open','price_countered')
  and exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user
   and cardinality(coalesce(p.service_areas,'{}'::text[]))>0
   and exists(select 1 from unnest(p.service_areas) a where
    private.normalize_maaref_city(a)=private.normalize_maaref_city(r.destination_city)
    or private.normalize_maaref_city(a) like '%'||private.normalize_maaref_city(r.destination_city)||'%'
    or private.normalize_maaref_city(r.destination_city) like '%'||private.normalize_maaref_city(a)||'%'))
  and not exists(select 1 from public.memberships m join public.organizations co on co.id=m.organization_id
   where m.user_id=v_user and m.member_role='staff' and co.account_type='delivery_company')
 order by
  (6371*2*asin(sqrt(least(1,power(sin(radians(r.pickup_latitude-v_lat)/2),2)+cos(radians(v_lat))*cos(radians(r.pickup_latitude))*power(sin(radians(r.pickup_longitude-v_lng)/2),2))))),
  r.created_at
 limit 50;
end; $$;


-- Keep restaurant managers informed as the courier advances the assigned task.
create or replace function public.update_my_restaurant_courier_assignment(
 p_assignment_id uuid,p_next_status text
) returns text language plpgsql security definer set search_path=''
as $$
declare v_assignment public.restaurant_courier_assignments%rowtype;
 v_restaurant uuid;v_title text;v_notification_title text;v_notification_body text;
 v_member record;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select * into v_assignment from public.restaurant_courier_assignments
  where id=p_assignment_id and courier_user_id=auth.uid() for update;
 if v_assignment.id is null then raise exception 'Assignment not found' using errcode='42501'; end if;
 if (v_assignment.status='assigned' and p_next_status='heading_to_pickup') then
  update public.restaurant_courier_assignments set status=p_next_status,heading_to_pickup_at=now(),updated_at=now() where id=p_assignment_id;
 elsif (v_assignment.status='heading_to_pickup' and p_next_status='picked_up') then
  update public.restaurant_courier_assignments set status=p_next_status,picked_up_at=now(),updated_at=now() where id=p_assignment_id;
 elsif (v_assignment.status='picked_up' and p_next_status='heading_to_destination') then
  update public.restaurant_courier_assignments set status=p_next_status,heading_to_destination_at=now(),updated_at=now() where id=p_assignment_id;
 elsif (v_assignment.status='heading_to_destination' and p_next_status='delivered') then
  update public.restaurant_courier_assignments set status=p_next_status,delivered_at=now(),updated_at=now() where id=p_assignment_id;
 else raise exception 'Invalid assignment status transition'; end if;
 select r.restaurant_organization_id,r.title into v_restaurant,v_title
  from public.restaurant_courier_requests r where r.id=v_assignment.request_id;
 if p_next_status='delivered' then
  update public.restaurant_courier_requests set status='completed',updated_at=now() where id=v_assignment.request_id;
 end if;
 v_notification_title:=case p_next_status
  when 'heading_to_pickup' then 'المندوب في طريقه إلى المطعم'
  when 'picked_up' then 'تم استلام الطلب من المطعم'
  when 'heading_to_destination' then 'الطلب في الطريق إلى العميل'
  when 'delivered' then 'تم تسليم طلب التوصيل'
  else 'تحديث طلب التوصيل' end;
 v_notification_body:=case p_next_status
  when 'heading_to_pickup' then 'بدأ المندوب التوجه إلى نقطة الاستلام.'
  when 'picked_up' then 'أكد المندوب استلام المهمة من المطعم.'
  when 'heading_to_destination' then 'استلم المندوب الطلب وبدأ التوجه إلى الوجهة.'
  when 'delivered' then 'أكد المندوب اكتمال التسليم وإغلاق المهمة.'
  else 'تم تحديث حالة مهمة التوصيل.' end;
 for v_member in select m.user_id from public.memberships m
  where m.organization_id=v_restaurant and m.member_role in ('owner','admin','manager') loop
  perform private.queue_maaref_notification(v_member.user_id,
   'restaurant-standalone-status:'||v_assignment.id::text||':'||p_next_status,
   'delivery',v_notification_title,v_notification_body,'restaurant.html',
   jsonb_build_object('request_id',v_assignment.request_id,'assignment_id',v_assignment.id,'status',p_next_status,'title',v_title));
 end loop;
 return p_next_status;
end; $$;


-- Restaurant requests a courier as soon as the order is confirmed. The
-- expected pickup time is stored separately; the courier may accept and head
-- toward the restaurant while the kitchen is still preparing the food.
create or replace function private.create_restaurant_food_order_delivery_request(
 p_restaurant_organization_id uuid,p_food_order_request_id uuid,p_title text,
 p_pickup_address text,p_pickup_latitude double precision,p_pickup_longitude double precision,
 p_pickup_accuracy_m double precision,p_ready_at timestamptz,p_dropoff_city text,p_notes text default null
) returns uuid language plpgsql security definer set search_path=''
as $$
declare
 v_order public.service_requests%rowtype;
 v_handoff public.delivery_handoff_details%rowtype;
 v_delivery_request_id uuid;
 v_restaurant_city text;
 v_trip_type text;
 v_dispatch jsonb;
 v_existing_status text;
begin
 if auth.uid() is null
  or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
  or not exists(select 1 from public.organizations o where o.id=p_restaurant_organization_id and o.account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 select * into v_order from public.service_requests r
  where r.id=p_food_order_request_id and r.request_type='food_order'
   and r.targeted_provider_organization_id=p_restaurant_organization_id
   and r.status in ('open','in_progress') for update;
 if v_order.id is null
  or not exists(select 1 from public.restaurant_order_operations op
   where op.request_id=v_order.id and op.restaurant_organization_id=p_restaurant_organization_id
    and op.status in ('confirmed','preparing','ready'))
  or not exists(select 1 from public.restaurant_order_items i
   where i.request_id=v_order.id and i.restaurant_organization_id=p_restaurant_organization_id) then
  raise exception 'Confirmed food order for this restaurant was not found' using errcode='42501';
 end if;
 select * into v_handoff from public.delivery_handoff_details h where h.request_id=v_order.id;
 if v_handoff.request_id is null then raise exception 'Customer delivery details are not available for this order'; end if;
 select o.city into v_restaurant_city from public.organizations o where o.id=p_restaurant_organization_id;
 if nullif(trim(p_title),'') is null or nullif(trim(p_pickup_address),'') is null
  or nullif(trim(coalesce(v_handoff.dropoff_city,p_dropoff_city)),'') is null
  or nullif(trim(v_restaurant_city),'') is null
  or p_pickup_latitude is null or p_pickup_latitude not between -90 and 90
  or p_pickup_longitude is null or p_pickup_longitude not between -180 and 180
  or p_pickup_accuracy_m is null or p_pickup_accuracy_m<0 or p_pickup_accuracy_m>100
  or p_ready_at is null then
  raise exception 'Complete pickup address, accurate GPS (100m or better), expected ready time and customer delivery city are required';
 end if;
 select r.id,r.status into v_delivery_request_id,v_existing_status
  from public.service_requests r where r.request_type='delivery' and r.parent_request_id=v_order.id limit 1;
 v_trip_type:=case when private.normalize_maaref_city(v_restaurant_city)=private.normalize_maaref_city(v_handoff.dropoff_city)
  then 'in_city' else 'intercity' end;
 if v_delivery_request_id is null then
  insert into public.service_requests(organization_id,created_by,request_type,title,details,city,status,is_public,parent_request_id)
  values(p_restaurant_organization_id,auth.uid(),'delivery','طلب توصيل طلب طعام: '||left(trim(p_title),150),
   coalesce(nullif(trim(p_notes),''),'مهمة توصيل مرتبطة بطلب طعام مؤكد داخل معارف.'),trim(v_restaurant_city),'open',false,v_order.id)
  returning id into v_delivery_request_id;
 elsif v_existing_status='cancelled' then
  update public.service_requests set status='open',title='طلب توصيل طلب طعام: '||left(trim(p_title),150),
   details=coalesce(nullif(trim(p_notes),''),'إعادة فتح مهمة توصيل لطلب طعام مؤكد داخل معارف.'),
   city=trim(v_restaurant_city),updated_at=now()
  where id=v_delivery_request_id and status='cancelled';
 end if;
 insert into public.delivery_request_pickup_locations(delivery_request_id,restaurant_organization_id,pickup_address,
  pickup_latitude,pickup_longitude,pickup_gps_accuracy_m,ready_at)
 values(v_delivery_request_id,p_restaurant_organization_id,trim(p_pickup_address),p_pickup_latitude,
  p_pickup_longitude,p_pickup_accuracy_m,p_ready_at)
 on conflict(delivery_request_id) do update set restaurant_organization_id=excluded.restaurant_organization_id,
  pickup_address=excluded.pickup_address,pickup_latitude=excluded.pickup_latitude,
  pickup_longitude=excluded.pickup_longitude,pickup_gps_accuracy_m=excluded.pickup_gps_accuracy_m,ready_at=excluded.ready_at;
 insert into public.delivery_handoff_details(request_id,contact_name,contact_phone,dropoff_address,
  dropoff_latitude,dropoff_longitude,dropoff_city,updated_at)
 values(v_delivery_request_id,v_handoff.contact_name,v_handoff.contact_phone,v_handoff.dropoff_address,
  v_handoff.dropoff_latitude,v_handoff.dropoff_longitude,coalesce(v_handoff.dropoff_city,p_dropoff_city),now())
 on conflict(request_id) do update set contact_name=excluded.contact_name,contact_phone=excluded.contact_phone,
  dropoff_address=excluded.dropoff_address,dropoff_latitude=excluded.dropoff_latitude,
  dropoff_longitude=excluded.dropoff_longitude,dropoff_city=excluded.dropoff_city,updated_at=now();
 insert into public.delivery_route_details(delivery_request_id,created_by,trip_type,pickup_address,
  pickup_latitude,pickup_longitude,dropoff_address,dropoff_latitude,dropoff_longitude,dropoff_city)
 values(v_delivery_request_id,auth.uid(),v_trip_type,trim(p_pickup_address),p_pickup_latitude,p_pickup_longitude,
  v_handoff.dropoff_address,v_handoff.dropoff_latitude,v_handoff.dropoff_longitude,
  coalesce(v_handoff.dropoff_city,p_dropoff_city))
 on conflict(delivery_request_id) do update set trip_type=excluded.trip_type,pickup_address=excluded.pickup_address,
  pickup_latitude=excluded.pickup_latitude,pickup_longitude=excluded.pickup_longitude,
  dropoff_address=excluded.dropoff_address,dropoff_latitude=excluded.dropoff_latitude,
  dropoff_longitude=excluded.dropoff_longitude,dropoff_city=excluded.dropoff_city;
 v_dispatch:=private.dispatch_ready_restaurant_food_order(v_delivery_request_id);
 return v_delivery_request_id;
end; $$;

-- Reuse the existing sequential nearest-courier dispatcher, but unlock it at
-- confirmed/preparing as well as ready. All its existing GPS, zone, schedule,
-- leave, capacity, offer-timeout, and company fallback guards remain in force.
create or replace function private.dispatch_ready_restaurant_food_order(p_delivery_request_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
 v_req public.service_requests%rowtype;
 v_parent_stage text;
 v_assignment public.platform_delivery_assignments%rowtype;
 v_attempt public.platform_delivery_dispatch_attempts%rowtype;
 v_next uuid;
 v_attempt_no integer;
 v_pick_lat double precision;
 v_pick_lng double precision;
 v_trip_type text;
 v_dropoff_city text;
 v_elapsed_seconds numeric:=0;
begin
 select * into v_req from public.service_requests r
 where r.id=p_delivery_request_id and r.request_type='delivery'
  and r.parent_request_id is not null and r.status in ('open','in_progress') for update;
 if v_req.id is null then return jsonb_build_object('state','not_eligible'); end if;
 select op.status into v_parent_stage
 from public.service_requests parent join public.restaurant_order_operations op on op.request_id=parent.id
 where parent.id=v_req.parent_request_id and parent.request_type='food_order'
  and parent.targeted_provider_organization_id=v_req.organization_id and op.restaurant_organization_id=v_req.organization_id;
 if v_parent_stage is null or v_parent_stage not in ('confirmed','preparing','ready') then return jsonb_build_object('state','food_order_not_confirmed'); end if;
 if exists(select 1 from public.restaurant_external_delivery_dispatch x where x.delivery_request_id=v_req.id and x.status='accepted') then
  return jsonb_build_object('state','company_partner_lane'); end if;
 select rd.pickup_latitude,rd.pickup_longitude,rd.trip_type,rd.dropoff_city
 into v_pick_lat,v_pick_lng,v_trip_type,v_dropoff_city
 from public.delivery_route_details rd where rd.delivery_request_id=v_req.id;
 if v_pick_lat is null or v_pick_lng is null or v_pick_lat not between -90 and 90 or v_pick_lng not between -180 and 180
  or (v_pick_lat=0 and v_pick_lng=0)
  or not exists(select 1 from public.delivery_route_details rd where rd.delivery_request_id=v_req.id
   and rd.dropoff_latitude is not null and rd.dropoff_longitude is not null
   and rd.dropoff_latitude between -90 and 90 and rd.dropoff_longitude between -180 and 180
   and not (rd.dropoff_latitude=0 and rd.dropoff_longitude=0)) then
  return jsonb_build_object('state','route_missing'); end if;
 if exists(select 1 from public.delivery_courier_assignments a where a.delivery_request_id=v_req.id
  and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered')) then
  return jsonb_build_object('state','company_assignment_active'); end if;
 select * into v_assignment from public.platform_delivery_assignments where delivery_request_id=v_req.id for update;
 if v_assignment.id is not null and v_assignment.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer','delivered') then
  return jsonb_build_object('state','platform_assignment_active','assignment_status',v_assignment.status); end if;
 if v_assignment.id is not null and v_assignment.status='offered' then
  select * into v_attempt from public.platform_delivery_dispatch_attempts
   where assignment_id=v_assignment.id and outcome='offered' order by attempt_number desc limit 1 for update;
  if v_attempt.id is not null and v_attempt.expires_at>now() then
   return jsonb_build_object('state','waiting','seconds_left',ceil(extract(epoch from(v_attempt.expires_at-now())))::int); end if;
  if v_attempt.id is not null then
   v_elapsed_seconds:=greatest(0,extract(epoch from(now()-v_attempt.offered_at)));
   update public.platform_delivery_dispatch_attempts set outcome='no_response',responded_at=now() where id=v_attempt.id;
   insert into public.platform_courier_response_metrics(user_id,response_score,missed_offers,late_seconds_total)
   values(v_assignment.courier_user_id,greatest(0,100-(v_elapsed_seconds*0.10)),1,ceil(v_elapsed_seconds)::bigint)
   on conflict(user_id) do update set
    response_score=greatest(0,public.platform_courier_response_metrics.response_score-(v_elapsed_seconds*0.10)),
    missed_offers=public.platform_courier_response_metrics.missed_offers+1,
    late_seconds_total=public.platform_courier_response_metrics.late_seconds_total+ceil(v_elapsed_seconds)::bigint,updated_at=now();
   insert into public.platform_delivery_events(assignment_id,event_type,details)
   values(v_assignment.id,'offer_expired',jsonb_build_object('courier_user_id',v_assignment.courier_user_id,
    'elapsed_seconds',ceil(v_elapsed_seconds),'response_score_penalty',round(v_elapsed_seconds*0.10,2)));
  end if;
  update public.platform_delivery_assignments set status='declined',responded_at=now(),updated_at=now() where id=v_assignment.id;
 end if;
 select p.user_id into v_next
 from public.platform_courier_profiles p join public.platform_courier_presence pr on pr.user_id=p.user_id
 where p.approval_status='approved' and cardinality(coalesce(p.service_areas,'{}'::text[]))>0
  and pr.is_available=true and pr.location_permission='granted' and pr.last_seen_at>now()-interval '3 minutes'
  and pr.current_latitude is not null and pr.current_longitude is not null
  and public.is_platform_courier_scheduled_now(p.user_id)
  and not exists(select 1 from public.platform_courier_leave_requests l where l.courier_user_id=p.user_id
   and l.status='approved' and l.starts_at<=now() and l.ends_at>now())
  and not exists(select 1 from public.memberships m join public.organizations o on o.id=m.organization_id
   where m.user_id=p.user_id and m.member_role='staff' and o.account_type='delivery_company')
  and exists(select 1 from unnest(p.service_areas) area where
   private.normalize_maaref_city(area)=private.normalize_maaref_city(v_req.city)
   or private.normalize_maaref_city(area) like '%'||private.normalize_maaref_city(v_req.city)||'%'
   or private.normalize_maaref_city(v_req.city) like '%'||private.normalize_maaref_city(area)||'%')
  and (not exists(select 1 from public.courier_zone_group_members zm
    join public.courier_zone_groups zg on zg.id=zm.group_id and zg.is_active
    where zm.user_id=p.user_id and zg.courier_source='platform')
   or exists(select 1 from public.courier_zone_group_members zm
    join public.courier_zone_groups zg on zg.id=zm.group_id and zg.is_active
    join public.courier_operating_zones zz on zz.group_id=zg.id and zz.is_active
    where zm.user_id=p.user_id and zg.courier_source='platform'
     and private.point_in_courier_polygon(v_pick_lat,v_pick_lng,zz.polygon_coordinates)))
  and not exists(select 1 from public.platform_delivery_dispatch_attempts x
   where x.delivery_request_id=v_req.id and x.courier_user_id=p.user_id)
  and not exists(select 1 from public.platform_delivery_assignments pending
   where pending.courier_user_id=p.user_id and pending.status='offered')
  and (select count(*) from public.platform_delivery_assignments a where a.courier_user_id=p.user_id
   and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))<2
 order by sqrt(power((pr.current_latitude-v_pick_lat)*111.0,2)
  +power((pr.current_longitude-v_pick_lng)*111.0*cos(radians(v_pick_lat)),2)),pr.last_seen_at desc
 limit 1 for update of p skip locked;
 if v_next is null then
  if v_assignment.id is not null and v_assignment.status in ('declined','failed') then
   update public.service_requests set status='open',updated_at=now() where id=v_req.id and status='in_progress'; end if;
  update public.restaurant_external_delivery_dispatch set status='pending',responded_at=null,
   response_notes='تعذر العثور على مندوب حر متاح بعد تجربة المندوبين؛ عاد الطلب لطابور شركات التوصيل.',updated_at=now()
   where delivery_request_id=v_req.id and status='cancelled'
    and response_notes='تم تحويل المهمة إلى مندوب معارف حر متاح.';
  return jsonb_build_object('state','no_available_courier','company_fallback_released',true);
 end if;
 if v_assignment.id is null then
  insert into public.platform_delivery_assignments(delivery_request_id,courier_user_id,status,offered_at,updated_at)
  values(v_req.id,v_next,'offered',now(),now()) returning * into v_assignment;
 else
  update public.platform_delivery_assignments set courier_user_id=v_next,status='offered',offered_at=now(),
   responded_at=null,picked_up_at=null,delivered_at=null,updated_at=now()
  where id=v_assignment.id returning * into v_assignment;
 end if;
 select coalesce(max(attempt_number),0)+1 into v_attempt_no
 from public.platform_delivery_dispatch_attempts where delivery_request_id=v_req.id;
 insert into public.platform_delivery_dispatch_attempts(delivery_request_id,assignment_id,courier_user_id,
  attempt_number,offered_at,expires_at,outcome)
 values(v_req.id,v_assignment.id,v_next,v_attempt_no,now(),now()+interval '45 seconds','offered');
 insert into public.platform_delivery_events(assignment_id,event_type,details)
 values(v_assignment.id,'offered',jsonb_build_object('courier_user_id',v_next,'attempt_number',v_attempt_no,'response_seconds',45));
 perform private.queue_maaref_notification(v_next,'restaurant-food-courier-offer:'||v_assignment.id::text||':'||v_attempt_no::text,
  'delivery','طلب مطعم قيد التجهيز للاستلام',left(coalesce(v_req.title,'طلب توصيل')||
  ' · أمامك 45 ثانية لقبول المهمة أو الاعتذار. وقت تجهيز المطعم المتوقع محفوظ في تفاصيل المهمة.',220),
  'courier.html',jsonb_build_object('assignment_id',v_assignment.id,'request_id',v_req.id,
   'attempt_number',v_attempt_no,'response_seconds',45));
 update public.restaurant_external_delivery_dispatch set status='cancelled',responded_at=now(),
  response_notes='تم تحويل المهمة إلى مندوب معارف حر متاح.' where delivery_request_id=v_req.id and status='pending';
 return jsonb_build_object('state','offered','assignment_id',v_assignment.id,'courier_user_id',v_next,
  'attempt_number',v_attempt_no,'response_seconds',45);
end; $$;

revoke all on function private.create_restaurant_food_order_delivery_request(uuid,uuid,text,text,double precision,double precision,double precision,timestamptz,text,text) from public,anon;
grant execute on function private.create_restaurant_food_order_delivery_request(uuid,uuid,text,text,double precision,double precision,double precision,timestamptz,text,text) to authenticated;
