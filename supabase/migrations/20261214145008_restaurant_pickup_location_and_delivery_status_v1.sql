
create table if not exists public.restaurant_pickup_locations (
  restaurant_organization_id uuid primary key references public.organizations(id) on delete cascade,
  pickup_address text not null check (char_length(trim(pickup_address)) between 3 and 300),
  pickup_latitude double precision not null check (pickup_latitude between -90 and 90),
  pickup_longitude double precision not null check (pickup_longitude between -180 and 180),
  gps_accuracy_m double precision not null check (gps_accuracy_m between 0 and 100),
  updated_by uuid references auth.users(id),
  updated_at timestamptz not null default now()
);
alter table public.restaurant_pickup_locations enable row level security;
revoke all on public.restaurant_pickup_locations from anon, authenticated;

create or replace function public.get_restaurant_pickup_location(p_restaurant_organization_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_row public.restaurant_pickup_locations%rowtype;
begin
 if (select auth.uid()) is null
   or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
   or not exists(select 1 from public.organizations where id=p_restaurant_organization_id and account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 select * into v_row from public.restaurant_pickup_locations
 where restaurant_organization_id=p_restaurant_organization_id;
 if v_row.restaurant_organization_id is null then return '{}'::jsonb; end if;
 return jsonb_build_object('pickup_address',v_row.pickup_address,'pickup_latitude',v_row.pickup_latitude,
  'pickup_longitude',v_row.pickup_longitude,'gps_accuracy_m',v_row.gps_accuracy_m,'updated_at',v_row.updated_at);
end;
$$;

create or replace function public.save_restaurant_pickup_location(
 p_restaurant_organization_id uuid,p_pickup_address text,p_latitude double precision,
 p_longitude double precision,p_accuracy_m double precision
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_row public.restaurant_pickup_locations%rowtype;
begin
 if (select auth.uid()) is null
   or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
   or not exists(select 1 from public.organizations where id=p_restaurant_organization_id and account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 if nullif(trim(p_pickup_address),'') is null or char_length(trim(p_pickup_address))>300
  or p_latitude is null or p_latitude not between -90 and 90
  or p_longitude is null or p_longitude not between -180 and 180
  or p_accuracy_m is null or p_accuracy_m<0 or p_accuracy_m>100 then
  raise exception 'عنوان الاستلام وإحداثيات GPS بدقة 100 متر أو أفضل مطلوبة';
 end if;
 insert into public.restaurant_pickup_locations(restaurant_organization_id,pickup_address,pickup_latitude,pickup_longitude,gps_accuracy_m,updated_by,updated_at)
 values(p_restaurant_organization_id,trim(p_pickup_address),p_latitude,p_longitude,p_accuracy_m,(select auth.uid()),now())
 on conflict(restaurant_organization_id) do update set pickup_address=excluded.pickup_address,
  pickup_latitude=excluded.pickup_latitude,pickup_longitude=excluded.pickup_longitude,
  gps_accuracy_m=excluded.gps_accuracy_m,updated_by=excluded.updated_by,updated_at=now()
 returning * into v_row;
 return jsonb_build_object('pickup_address',v_row.pickup_address,'pickup_latitude',v_row.pickup_latitude,
  'pickup_longitude',v_row.pickup_longitude,'gps_accuracy_m',v_row.gps_accuracy_m,'updated_at',v_row.updated_at);
end;
$$;

create or replace function public.get_restaurant_food_order_delivery_status(p_food_order_request_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare
 v_org uuid; v_delivery uuid; v_delivery_status text; v_platform_status text;
 v_company_status text; v_courier_name text; v_last_outcome text; v_attempts integer:=0;
begin
 select r.targeted_provider_organization_id into v_org
 from public.service_requests r
 where r.id=p_food_order_request_id and r.request_type='food_order';
 if v_org is null or not private.has_org_role(v_org,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 select d.id,d.status into v_delivery,v_delivery_status
 from public.service_requests d
 where d.parent_request_id=p_food_order_request_id and d.request_type='delivery'
 order by d.created_at desc limit 1;
 if v_delivery is null then return jsonb_build_object('state','not_created'); end if;
 select a.status,coalesce(cp.display_name,prof.full_name)
 into v_platform_status,v_courier_name
 from public.platform_delivery_assignments a
 left join public.platform_courier_profiles cp on cp.user_id=a.courier_user_id
 left join public.profiles prof on prof.id=a.courier_user_id
 where a.delivery_request_id=v_delivery
 order by a.updated_at desc limit 1;
 if v_platform_status is null then
  select a.status,coalesce(dp.display_name,prof.full_name)
  into v_company_status,v_courier_name
  from public.delivery_courier_assignments a
  left join public.delivery_courier_profiles dp on dp.organization_id=a.provider_organization_id and dp.courier_user_id=a.courier_user_id
  left join public.profiles prof on prof.id=a.courier_user_id
  where a.delivery_request_id=v_delivery
  order by case when a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer') then 0 else 1 end,a.updated_at desc limit 1;
 end if;
 select count(*)::integer into v_attempts from public.platform_delivery_dispatch_attempts where delivery_request_id=v_delivery;
 select outcome into v_last_outcome from public.platform_delivery_dispatch_attempts
 where delivery_request_id=v_delivery order by attempt_number desc limit 1;
 return jsonb_build_object('state',case
   when v_delivery_status='completed' then 'delivered'
   when v_delivery_status='cancelled' then 'cancelled'
   when coalesce(v_platform_status,v_company_status) is not null then coalesce(v_platform_status,v_company_status)
   else 'waiting_for_courier' end,
  'delivery_request_id',v_delivery,'delivery_status',v_delivery_status,
  'platform_assignment_status',v_platform_status,'company_assignment_status',v_company_status,
  'courier_name',v_courier_name,'dispatch_attempts',v_attempts,'last_dispatch_outcome',v_last_outcome);
end;
$$;

revoke all on function public.get_restaurant_pickup_location(uuid) from public,anon;
revoke all on function public.save_restaurant_pickup_location(uuid,text,double precision,double precision,double precision) from public,anon;
revoke all on function public.get_restaurant_food_order_delivery_status(uuid) from public,anon;
grant execute on function public.get_restaurant_pickup_location(uuid) to authenticated;
grant execute on function public.save_restaurant_pickup_location(uuid,text,double precision,double precision,double precision) to authenticated;
grant execute on function public.get_restaurant_food_order_delivery_status(uuid) to authenticated;
