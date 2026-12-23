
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
 values(v_uid,v_driver.full_name,v_driver.service_area,coalesce(v_route.route_group_name,v_route.route_name)||' · '||case when v_route.direction='return' then 'عودة' else 'ذهاب' end||' · '||v_route.route_name,v_driver.vehicle_type,v_driver.plate_number,v_driver.vehicle_seats,p_available_seats,p_lat,p_lng,p_accuracy_m,now(),v_fare.id,v_fare.fare_per_seat,v_fare.booking_fee,v_commission,v_route.id,p_available_seats)
 returning * into v_trip;
 return jsonb_build_object('ok',true,'trip_id',v_trip.id,'available_seats',v_trip.available_seats,'status',v_trip.status,'fare_per_seat',v_trip.fare_per_seat,'booking_fee',v_trip.booking_fee,'platform_commission_percent',v_trip.platform_commission_percent,'route_id',v_route.id,'route_capacity_seats',v_trip.route_capacity_seats);
end; $$;
