
alter table public.bus_trips add column if not exists route_capacity_seats integer;
update public.bus_trips set route_capacity_seats=total_seats where route_capacity_seats is null;
alter table public.bus_trips alter column route_capacity_seats set not null;
alter table public.bus_trips alter column route_capacity_seats set default 0;

create or replace function private.bus_segment_available_seats(p_trip_id uuid,p_from_order integer,p_to_order integer)
returns integer language plpgsql security definer set search_path=''
as $$
declare v_route uuid; v_total integer; v_available integer;
begin
 select route_id,coalesce(nullif(route_capacity_seats,0),total_seats) into v_route,v_total from public.bus_trips where id=p_trip_id;
 if v_route is null or p_from_order is null or p_to_order is null or p_from_order>=p_to_order then return 0; end if;
 with route_segments as (
  select stop_order as from_order,lead(stop_order) over(order by stop_order) as to_order from public.bus_route_stops where route_id=v_route and is_active
 ), occupancy as (
  select rs.from_order,rs.to_order,
   v_total-coalesce((select sum(b.seats_count) from public.bus_bookings b where b.trip_id=p_trip_id and b.status in ('confirmed','boarded')
    and b.pickup_stop_order<=rs.from_order and b.dropoff_stop_order>=rs.to_order),0) as free_seats
  from route_segments rs where rs.to_order is not null and rs.from_order>=p_from_order and rs.to_order<=p_to_order
 )
 select min(free_seats) into v_available from occupancy;
 return greatest(0,coalesce(v_available,0));
end; $$;

create or replace function private.bus_refresh_trip_capacity(p_trip_id uuid)
returns integer language plpgsql security definer set search_path=''
as $$
declare v_route uuid; v_total integer; v_max_free integer;
begin
 select route_id,coalesce(nullif(route_capacity_seats,0),total_seats) into v_route,v_total from public.bus_trips where id=p_trip_id for update;
 if not found then return 0; end if;
 with route_segments as (
  select stop_order as from_order,lead(stop_order) over(order by stop_order) as to_order from public.bus_route_stops where route_id=v_route and is_active
 ), occupancy as (
  select v_total-coalesce((select sum(b.seats_count) from public.bus_bookings b where b.trip_id=p_trip_id and b.status in ('confirmed','boarded')
   and b.pickup_stop_order<=rs.from_order and b.dropoff_stop_order>=rs.to_order),0) as free_seats
  from route_segments rs where rs.to_order is not null
 )
 select greatest(0,coalesce(max(free_seats),v_total)) into v_max_free from occupancy;
 update public.bus_trips set available_seats=v_max_free,status=case when v_max_free=0 then 'full' else 'open' end,updated_at=now()
 where id=p_trip_id and status in ('open','full');
 return v_max_free;
end; $$;

create or replace function public.bus_start_trip(p_lat double precision,p_lng double precision,p_accuracy_m double precision,p_route_label text,p_available_seats integer,p_fare_rule_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=(select auth.uid()); v_driver public.bus_driver_profiles; v_trip public.bus_trips; v_fare public.bus_fare_rules; v_route public.bus_routes; v_commission numeric(5,2); v_stops integer;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if not public.platform_feature_is_enabled('bus_service') then raise exception 'تشغيل رحلات الباصات متوقف مؤقتًا من الإدارة'; end if;
 if p_lat is null or p_lng is null or abs(p_lat)>90 or abs(p_lng)>180 then raise exception 'موقع السيارة غير صالح'; end if;
 select * into v_driver from public.bus_driver_profiles where user_id=v_uid for update;
 if not found or v_driver.approval_status<>'approved' or not v_driver.is_active then raise exception 'حساب السائق لم يعتمد أو موقوف من الإدارة'; end if;
 if p_available_seats is null or p_available_seats<1 or p_available_seats>v_driver.vehicle_seats then raise exception 'عدد المقاعد الفاضية لازم يكون من 1 إلى سعة العربية المسجلة'; end if;
 select * into v_fare from public.bus_fare_rules where id=p_fare_rule_id and is_active for share;
 if not found or v_fare.service_area<>v_driver.service_area or v_fare.vehicle_type<>v_driver.vehicle_type then raise exception 'اختر تعريفة معتمدة لنوع عربيتك ومنطقة تشغيلك'; end if;
 select * into v_route from public.bus_routes where fare_rule_id=v_fare.id and is_active for share;
 if not found then raise exception 'خط السير لم يتم إعداده واعتماده من الإدارة بعد'; end if;
 select count(*) into v_stops from public.bus_route_stops where route_id=v_route.id and is_active;
 if v_stops<2 then raise exception 'خط السير يحتاج محطتي بداية ونهاية على الأقل'; end if;
 if exists(select 1 from public.bus_trips where driver_id=v_uid and status in ('open','full')) then raise exception 'لديك رحلة مفتوحة بالفعل'; end if;
 select platform_commission_percent into v_commission from public.bus_platform_settings where id=true;
 insert into public.bus_trips(driver_id,driver_name,service_area,route_label,vehicle_type,plate_number,total_seats,available_seats,current_lat,current_lng,location_accuracy_m,location_updated_at,fare_rule_id,fare_per_seat,booking_fee,platform_commission_percent,route_id,route_capacity_seats)
 values(v_uid,v_driver.full_name,v_driver.service_area,v_route.route_name,v_driver.vehicle_type,v_driver.plate_number,v_driver.vehicle_seats,p_available_seats,p_lat,p_lng,p_accuracy_m,now(),v_fare.id,v_fare.fare_per_seat,v_fare.booking_fee,v_commission,v_route.id,p_available_seats)
 returning * into v_trip;
 return jsonb_build_object('ok',true,'trip_id',v_trip.id,'available_seats',v_trip.available_seats,'status',v_trip.status,'fare_per_seat',v_trip.fare_per_seat,'booking_fee',v_trip.booking_fee,'platform_commission_percent',v_trip.platform_commission_percent,'route_id',v_route.id,'route_capacity_seats',v_trip.route_capacity_seats);
end; $$;
