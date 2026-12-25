
alter table public.bus_trips add column if not exists driver_name text not null default 'سائق معارف';
alter table public.bus_bookings add column if not exists customer_name text not null default 'عميل معارف';
alter table public.bus_bookings add column if not exists customer_phone text;
create or replace function public.bus_start_trip(p_lat double precision,p_lng double precision,p_accuracy_m double precision default null,p_route_label text default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := (select auth.uid()); v_driver public.bus_driver_profiles; v_trip public.bus_trips;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_lat is null or p_lng is null or abs(p_lat)>90 or abs(p_lng)>180 then raise exception 'موقع السيارة غير صالح'; end if;
 select * into v_driver from public.bus_driver_profiles where user_id=v_uid for update;
 if not found or v_driver.approval_status<>'approved' or not v_driver.is_active then raise exception 'حساب السائق لم يعتمد أو موقوف من الإدارة'; end if;
 if exists(select 1 from public.bus_trips where driver_id=v_uid and status in ('open','full')) then raise exception 'لديك رحلة مفتوحة بالفعل'; end if;
 insert into public.bus_trips(driver_id,driver_name,service_area,route_label,vehicle_type,plate_number,total_seats,available_seats,current_lat,current_lng,location_accuracy_m,location_updated_at)
 values(v_uid,v_driver.full_name,v_driver.service_area,nullif(trim(p_route_label),''),v_driver.vehicle_type,v_driver.plate_number,v_driver.vehicle_seats,v_driver.vehicle_seats,p_lat,p_lng,p_accuracy_m,now())
 returning * into v_trip;
 return jsonb_build_object('ok',true,'trip_id',v_trip.id,'available_seats',v_trip.available_seats,'status',v_trip.status);
end; $$;
create or replace function public.bus_book_seats(p_trip_id uuid,p_seats_count integer,p_pickup_lat double precision,p_pickup_lng double precision,p_pickup_label text default 'موقعي على الخريطة')
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := (select auth.uid()); v_trip public.bus_trips; v_booking public.bus_bookings; v_name text; v_phone text;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_seats_count<1 or p_seats_count>8 or p_pickup_lat is null or p_pickup_lng is null or abs(p_pickup_lat)>90 or abs(p_pickup_lng)>180 then raise exception 'راجع عدد المقاعد وموقع الاستلام'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found or v_trip.status<>'open' or v_trip.available_seats<p_seats_count then raise exception 'المقاعد المطلوبة لم تعد متاحة'; end if;
 if v_trip.driver_id=v_uid then raise exception 'لا يمكنك حجز مقعد في رحلتك'; end if;
 if exists(select 1 from public.bus_bookings where trip_id=p_trip_id and customer_id=v_uid and status in ('confirmed','boarded')) then raise exception 'لديك حجز نشط بالفعل في هذه الرحلة'; end if;
 select coalesce(full_name,'عميل معارف'),phone into v_name,v_phone from public.profiles where id=v_uid;
 insert into public.bus_bookings(trip_id,customer_id,customer_name,customer_phone,seats_count,pickup_lat,pickup_lng,pickup_label)
 values(p_trip_id,v_uid,coalesce(v_name,'عميل معارف'),v_phone,p_seats_count,p_pickup_lat,p_pickup_lng,coalesce(nullif(trim(p_pickup_label),''),'موقع محدد على الخريطة'))
 returning * into v_booking;
 update public.bus_trips set available_seats=available_seats-p_seats_count,status=case when available_seats-p_seats_count=0 then 'full' else 'open' end,updated_at=now() where id=p_trip_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_trip.driver_id,'bus_new_booking_'||v_booking.id::text,'delivery','حجز جديد في رحلتك',v_name||' حجز '||p_seats_count||' مقعد. افتح الخريطة لمشاهدة نقطة الاستلام.','./bus.html#driver',jsonb_build_object('trip_id',p_trip_id,'booking_id',v_booking.id));
 return jsonb_build_object('ok',true,'booking_id',v_booking.id,'seats_reserved',p_seats_count,'message','تم تأكيد حجز المقاعد');
end; $$;
create or replace function public.bus_admin_set_driver_status(p_user_id uuid,p_status text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_trip record; v_booking record;
begin
 if not (select private.is_platform_admin()) then raise exception 'غير مصرح للإدارة'; end if;
 if p_status not in ('approved','rejected','suspended') then raise exception 'حالة اعتماد غير صحيحة'; end if;
 update public.bus_driver_profiles set approval_status=p_status,is_active=(p_status='approved'),updated_at=now() where user_id=p_user_id;
 if not found then raise exception 'السائق غير موجود'; end if;
 if p_status in ('rejected','suspended') then
  for v_trip in select id from public.bus_trips where driver_id=p_user_id and status in ('open','full') for update loop
   update public.bus_trips set status='cancelled',ended_at=now(),updated_at=now() where id=v_trip.id;
   for v_booking in select customer_id,id from public.bus_bookings where trip_id=v_trip.id and status='confirmed' for update loop
    update public.bus_bookings set status='cancelled',cancelled_at=now(),updated_at=now() where id=v_booking.id;
    insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
    values(v_booking.customer_id,'bus_trip_cancelled_'||v_booking.id::text,'delivery','تم إلغاء رحلة الباص','تم إلغاء الرحلة بواسطة الإدارة. يرجى اختيار رحلة أخرى.','./bus.html',jsonb_build_object('booking_id',v_booking.id,'trip_id',v_trip.id));
   end loop;
  end loop;
 end if;
 return jsonb_build_object('ok',true,'status',p_status);
end; $$;
notify pgrst,'reload schema';
