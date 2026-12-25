
drop function if exists public.bus_start_trip(double precision,double precision,double precision,text);
create function public.bus_start_trip(
 p_lat double precision,p_lng double precision,p_accuracy_m double precision,
 p_route_label text,p_available_seats integer
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := (select auth.uid()); v_driver public.bus_driver_profiles; v_trip public.bus_trips;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_lat is null or p_lng is null or abs(p_lat)>90 or abs(p_lng)>180 then raise exception 'موقع السيارة غير صالح'; end if;
 select * into v_driver from public.bus_driver_profiles where user_id=v_uid for update;
 if not found or v_driver.approval_status<>'approved' or not v_driver.is_active then raise exception 'حساب السائق لم يعتمد أو موقوف من الإدارة'; end if;
 if p_available_seats is null or p_available_seats<1 or p_available_seats>v_driver.vehicle_seats then raise exception 'عدد المقاعد الفاضية لازم يكون من 1 إلى سعة العربية المسجلة'; end if;
 if exists(select 1 from public.bus_trips where driver_id=v_uid and status in ('open','full')) then raise exception 'لديك رحلة مفتوحة بالفعل'; end if;
 insert into public.bus_trips(driver_id,driver_name,service_area,route_label,vehicle_type,plate_number,total_seats,available_seats,current_lat,current_lng,location_accuracy_m,location_updated_at)
 values(v_uid,v_driver.full_name,v_driver.service_area,nullif(trim(p_route_label),''),v_driver.vehicle_type,v_driver.plate_number,v_driver.vehicle_seats,p_available_seats,p_lat,p_lng,p_accuracy_m,now())
 returning * into v_trip;
 return jsonb_build_object('ok',true,'trip_id',v_trip.id,'available_seats',v_trip.available_seats,'status',v_trip.status);
end; $$;
revoke all on function public.bus_start_trip(double precision,double precision,double precision,text,integer) from public,anon;
grant execute on function public.bus_start_trip(double precision,double precision,double precision,text,integer) to authenticated;
notify pgrst,'reload schema';
