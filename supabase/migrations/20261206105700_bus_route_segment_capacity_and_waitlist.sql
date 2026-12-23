
create or replace function private.bus_segment_available_seats(p_trip_id uuid,p_from_order integer,p_to_order integer)
returns integer language plpgsql security definer set search_path=''
as $$
declare v_route uuid; v_total integer; v_available integer;
begin
 select route_id,total_seats into v_route,v_total from public.bus_trips where id=p_trip_id;
 if v_route is null or p_from_order is null or p_to_order is null or p_from_order>=p_to_order then return 0; end if;
 with route_segments as (
  select stop_order as from_order,lead(stop_order) over(order by stop_order) as to_order
  from public.bus_route_stops where route_id=v_route and is_active
 ), occupancy as (
  select rs.from_order,rs.to_order,
   v_total-coalesce((select sum(b.seats_count) from public.bus_bookings b where b.trip_id=p_trip_id
    and b.status in ('confirmed','boarded') and b.pickup_stop_order<=rs.from_order and b.dropoff_stop_order>=rs.to_order),0) as free_seats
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
 select route_id,total_seats into v_route,v_total from public.bus_trips where id=p_trip_id for update;
 if not found then return 0; end if;
 with route_segments as (
  select stop_order as from_order,lead(stop_order) over(order by stop_order) as to_order
  from public.bus_route_stops where route_id=v_route and is_active
 ), occupancy as (
  select v_total-coalesce((select sum(b.seats_count) from public.bus_bookings b where b.trip_id=p_trip_id
   and b.status in ('confirmed','boarded') and b.pickup_stop_order<=rs.from_order and b.dropoff_stop_order>=rs.to_order),0) as free_seats
  from route_segments rs where rs.to_order is not null
 )
 select greatest(0,coalesce(max(free_seats),v_total)) into v_max_free from occupancy;
 update public.bus_trips set available_seats=v_max_free,status=case when v_max_free=0 then 'full' else 'open' end,updated_at=now()
 where id=p_trip_id and status in ('open','full');
 return v_max_free;
end; $$;

create or replace function public.bus_route_segment_availability(p_trip_id uuid,p_from_stop_id uuid,p_to_stop_id uuid)
returns integer language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=(select auth.uid()); v_trip public.bus_trips; v_from integer; v_to integer;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id and status in ('open','full');
 if not found or v_trip.boarding_closed_at is not null then raise exception 'الرحلة لم تعد متاحة للحجز'; end if;
 select stop_order into v_from from public.bus_route_stops where id=p_from_stop_id and route_id=v_trip.route_id and is_active and stop_type in ('boarding','both');
 select stop_order into v_to from public.bus_route_stops where id=p_to_stop_id and route_id=v_trip.route_id and is_active and stop_type in ('alighting','both');
 if v_from is null or v_to is null or v_from>=v_to then raise exception 'اختر محطتي ركوب ونزول بالترتيب الصحيح'; end if;
 return private.bus_segment_available_seats(p_trip_id,v_from,v_to);
end; $$;

create or replace function public.bus_book_seats(p_trip_id uuid,p_seats_count integer,p_pickup_lat double precision,p_pickup_lng double precision,p_pickup_label text,p_dropoff_lat double precision,p_dropoff_lng double precision,p_dropoff_label text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=(select auth.uid()); v_trip public.bus_trips; v_booking public.bus_bookings; v_name text; v_phone text; v_total numeric(10,2);
 v_pick public.bus_route_stops; v_drop public.bus_route_stops; v_segment public.bus_route_segment_fares; v_segment_available integer;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if not public.platform_feature_is_enabled('bus_service') then raise exception 'حجز الباصات متوقف مؤقتًا من الإدارة'; end if;
 if p_seats_count not between 1 and 8 or p_pickup_lat is null or p_pickup_lng is null or p_dropoff_lat is null or p_dropoff_lng is null
 or abs(p_pickup_lat)>90 or abs(p_pickup_lng)>180 or abs(p_dropoff_lat)>90 or abs(p_dropoff_lng)>180 then raise exception 'حدد محطة الركوب ومحطة النزول وعدد المقاعد'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found or v_trip.status not in ('open','full') or v_trip.boarding_closed_at is not null then raise exception 'الحجز مغلق أو الصعود بدأ بالفعل'; end if;
 if v_trip.driver_id=v_uid then raise exception 'لا يمكنك حجز مقعد في رحلتك'; end if;
 if v_trip.route_id is null then raise exception 'هذا الخط لم يتم تحديثه بالمحطات بعد؛ اختر رحلة أخرى'; end if;
 if exists(select 1 from public.bus_bookings where trip_id=p_trip_id and customer_id=v_uid and status in ('confirmed','boarded')) then raise exception 'لديك حجز نشط بالفعل في هذه الرحلة'; end if;
 v_pick:=private.bus_nearest_route_stop(v_trip.route_id,p_pickup_lat,p_pickup_lng,array['boarding','both']);
 v_drop:=private.bus_nearest_route_stop(v_trip.route_id,p_dropoff_lat,p_dropoff_lng,array['alighting','both']);
 if v_pick.id is null or 6371000*2*asin(sqrt(power(sin(radians(v_pick.lat-p_pickup_lat)/2),2)+cos(radians(p_pickup_lat))*cos(radians(v_pick.lat))*power(sin(radians(v_pick.lng-p_pickup_lng)/2),2)))>250 then raise exception 'اختر نقطة ركوب من محطات خط السير المعتمدة (حتى 250 متر من المحطة)'; end if;
 if v_drop.id is null or 6371000*2*asin(sqrt(power(sin(radians(v_drop.lat-p_dropoff_lat)/2),2)+cos(radians(p_dropoff_lat))*cos(radians(v_drop.lat))*power(sin(radians(v_drop.lng-p_dropoff_lng)/2),2)))>250 then raise exception 'اختر نقطة نزول من محطات خط السير المعتمدة (حتى 250 متر من المحطة)'; end if;
 if v_drop.stop_order<=v_pick.stop_order then raise exception 'محطة النزول يجب أن تكون بعد محطة الركوب على نفس خط السير'; end if;
 v_segment_available:=private.bus_segment_available_seats(p_trip_id,v_pick.stop_order,v_drop.stop_order);
 if v_segment_available<p_seats_count then raise exception 'المقاعد غير كافية في الجزء المحدد من الرحلة. المتاح لهذا الجزء: %',v_segment_available; end if;
 select * into v_segment from public.bus_route_segment_fares where route_id=v_trip.route_id and from_stop_id=v_pick.id and to_stop_id=v_drop.id;
 if not found then raise exception 'سعر هذا الجزء من خط السير لم تعتمده الإدارة بعد؛ اختر محطات أخرى'; end if;
 select coalesce(full_name,'عميل معارف'),phone into v_name,v_phone from public.profiles where id=v_uid;
 v_total:=round(v_segment.fare_per_seat*p_seats_count+v_trip.booking_fee,2);
 insert into public.bus_bookings(trip_id,customer_id,customer_name,customer_phone,seats_count,pickup_lat,pickup_lng,pickup_label,dropoff_lat,dropoff_lng,dropoff_label,fare_per_seat,booking_fee,total_fare,route_id,pickup_stop_id,dropoff_stop_id,pickup_stop_order,dropoff_stop_order)
 values(p_trip_id,v_uid,coalesce(v_name,'عميل معارف'),v_phone,p_seats_count,v_pick.lat,v_pick.lng,v_pick.stop_name,v_drop.lat,v_drop.lng,v_drop.stop_name,v_segment.fare_per_seat,v_trip.booking_fee,v_total,v_trip.route_id,v_pick.id,v_drop.id,v_pick.stop_order,v_drop.stop_order)
 returning * into v_booking;
 perform private.bus_refresh_trip_capacity(p_trip_id);
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_trip.driver_id,'bus_new_booking_'||v_booking.id::text,'delivery','حجز جديد في رحلتك',v_name||' حجز '||p_seats_count||' مقعد. الركوب: '||v_pick.stop_name||' — النزول: '||v_drop.stop_name||' — الإجمالي '||v_total||' جنيه.','./bus.html#driver',jsonb_build_object('trip_id',p_trip_id,'booking_id',v_booking.id,'dropoff_label',v_drop.stop_name,'total_fare',v_total));
 return jsonb_build_object('ok',true,'booking_id',v_booking.id,'seats_reserved',p_seats_count,'segment_available_before_booking',v_segment_available,'fare_per_seat',v_segment.fare_per_seat,'booking_fee',v_trip.booking_fee,'total_fare',v_total,'pickup_stop',v_pick.stop_name,'dropoff_stop',v_drop.stop_name,'message','تم تأكيد الحجز من '||v_pick.stop_name||' إلى '||v_drop.stop_name||'. الإجمالي '||v_total||' جنيه');
end; $$;

create or replace function public.bus_join_waitlist(p_trip_id uuid,p_seats_count integer,p_pickup_lat double precision,p_pickup_lng double precision,p_pickup_label text,p_dropoff_lat double precision,p_dropoff_lng double precision,p_dropoff_label text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=(select auth.uid()); v_trip public.bus_trips; v_name text; v_phone text; v_id uuid; v_total numeric(10,2);
 v_pick public.bus_route_stops; v_drop public.bus_route_stops; v_segment public.bus_route_segment_fares; v_available integer;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if not public.platform_feature_is_enabled('bus_service') then raise exception 'حجز الباصات متوقف مؤقتًا من الإدارة'; end if;
 if p_seats_count not between 1 and 8 or p_pickup_lat is null or p_pickup_lng is null or p_dropoff_lat is null or p_dropoff_lng is null
 or abs(p_pickup_lat)>90 or abs(p_pickup_lng)>180 or abs(p_dropoff_lat)>90 or abs(p_dropoff_lng)>180 then raise exception 'حدد محطة الركوب ومحطة النزول وعدد المقاعد'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found or v_trip.status not in ('open','full') or v_trip.boarding_closed_at is not null then raise exception 'الصعود مغلق أو الرحلة لم تعد متاحة'; end if;
 if v_trip.driver_id=v_uid then raise exception 'لا يمكنك الانضمام لقائمة انتظار رحلتك'; end if;
 if v_trip.route_id is null then raise exception 'هذا الخط لم يتم تحديثه بالمحطات بعد'; end if;
 if exists(select 1 from public.bus_bookings where trip_id=p_trip_id and customer_id=v_uid and status in ('confirmed','boarded')) then raise exception 'لديك حجز نشط بالفعل'; end if;
 if exists(select 1 from public.bus_waitlist where trip_id=p_trip_id and customer_id=v_uid and status='waiting') then raise exception 'أنت بالفعل في قائمة انتظار هذه الرحلة'; end if;
 v_pick:=private.bus_nearest_route_stop(v_trip.route_id,p_pickup_lat,p_pickup_lng,array['boarding','both']);
 v_drop:=private.bus_nearest_route_stop(v_trip.route_id,p_dropoff_lat,p_dropoff_lng,array['alighting','both']);
 if v_pick.id is null or 6371000*2*asin(sqrt(power(sin(radians(v_pick.lat-p_pickup_lat)/2),2)+cos(radians(p_pickup_lat))*cos(radians(v_pick.lat))*power(sin(radians(v_pick.lng-p_pickup_lng)/2),2)))>250
 or v_drop.id is null or 6371000*2*asin(sqrt(power(sin(radians(v_drop.lat-p_dropoff_lat)/2),2)+cos(radians(p_dropoff_lat))*cos(radians(v_drop.lat))*power(sin(radians(v_drop.lng-p_dropoff_lng)/2),2)))>250 then raise exception 'اختر محطتي ركوب ونزول معتمدتين على خط السير'; end if;
 if v_drop.stop_order<=v_pick.stop_order then raise exception 'محطة النزول يجب أن تكون بعد محطة الركوب'; end if;
 v_available:=private.bus_segment_available_seats(p_trip_id,v_pick.stop_order,v_drop.stop_order);
 if v_available>=p_seats_count then raise exception 'توجد مقاعد متاحة لهذا الجزء الآن؛ احجز مباشرة'; end if;
 select * into v_segment from public.bus_route_segment_fares where route_id=v_trip.route_id and from_stop_id=v_pick.id and to_stop_id=v_drop.id;
 if not found then raise exception 'سعر هذا الجزء لم تعتمده الإدارة بعد'; end if;
 select coalesce(full_name,'عميل معارف'),phone into v_name,v_phone from public.profiles where id=v_uid;
 v_total:=round(v_segment.fare_per_seat*p_seats_count+v_trip.booking_fee,2);
 insert into public.bus_waitlist(trip_id,customer_id,customer_name,customer_phone,seats_count,pickup_lat,pickup_lng,pickup_label,dropoff_lat,dropoff_lng,dropoff_label,fare_per_seat,booking_fee,total_fare,route_id,pickup_stop_id,dropoff_stop_id,pickup_stop_order,dropoff_stop_order)
 values(p_trip_id,v_uid,coalesce(v_name,'عميل معارف'),v_phone,p_seats_count,v_pick.lat,v_pick.lng,v_pick.stop_name,v_drop.lat,v_drop.lng,v_drop.stop_name,v_segment.fare_per_seat,v_trip.booking_fee,v_total,v_trip.route_id,v_pick.id,v_drop.id,v_pick.stop_order,v_drop.stop_order)
 returning id into v_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_uid,'bus_waitlist_joined_'||v_id::text,'delivery','تمت إضافتك لقائمة انتظار الباص','الركوب: '||v_pick.stop_name||' — النزول: '||v_drop.stop_name||'. الأجرة المقدرة '||v_total||' جنيه. لن يتم تحصيلها إلا بعد تأكيد الحجز.','./bus.html',jsonb_build_object('trip_id',p_trip_id,'waitlist_id',v_id,'total_fare',v_total));
 return jsonb_build_object('ok',true,'waitlist_id',v_id,'available_seats_for_segment',v_available,'total_fare',v_total,'message','تمت إضافتك لقائمة الانتظار من '||v_pick.stop_name||' إلى '||v_drop.stop_name||'. الأجرة المتوقعة '||v_total||' جنيه.');
end; $$;

create or replace function private.promote_bus_waitlist(p_trip_id uuid)
returns integer language plpgsql security definer set search_path=''
as $$
declare v_trip public.bus_trips; v_wait public.bus_waitlist; v_count integer:=0;
begin
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found or v_trip.boarding_closed_at is not null or v_trip.status not in ('open','full') then return 0; end if;
 loop
  select w.* into v_wait from public.bus_waitlist w where w.trip_id=v_trip.id and w.status='waiting'
   and private.bus_segment_available_seats(p_trip_id,w.pickup_stop_order,w.dropoff_stop_order)>=w.seats_count
  order by w.created_at,w.id limit 1 for update skip locked;
  exit when not found;
  insert into public.bus_bookings(trip_id,customer_id,customer_name,customer_phone,seats_count,pickup_lat,pickup_lng,pickup_label,dropoff_lat,dropoff_lng,dropoff_label,fare_per_seat,booking_fee,total_fare,route_id,pickup_stop_id,dropoff_stop_id,pickup_stop_order,dropoff_stop_order)
  values(v_trip.id,v_wait.customer_id,v_wait.customer_name,v_wait.customer_phone,v_wait.seats_count,v_wait.pickup_lat,v_wait.pickup_lng,v_wait.pickup_label,v_wait.dropoff_lat,v_wait.dropoff_lng,v_wait.dropoff_label,v_wait.fare_per_seat,v_wait.booking_fee,v_wait.total_fare,v_wait.route_id,v_wait.pickup_stop_id,v_wait.dropoff_stop_id,v_wait.pickup_stop_order,v_wait.dropoff_stop_order);
  update public.bus_waitlist set status='promoted',updated_at=now() where id=v_wait.id;
  perform private.bus_refresh_trip_capacity(p_trip_id);
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(v_wait.customer_id,'bus_waitlist_promoted_'||v_wait.id::text,'delivery','اتأكد حجزك في الباص','تم تأكيد حجزك تلقائيًا. نقطة النزول: '||coalesce(v_wait.dropoff_label,'غير محددة')||'. إجمالي الأجرة '||coalesce(v_wait.total_fare,0)||' جنيه.','./bus.html',jsonb_build_object('trip_id',v_trip.id,'waitlist_id',v_wait.id,'dropoff_label',v_wait.dropoff_label,'total_fare',v_wait.total_fare));
  v_count:=v_count+1;
 end loop;
 return v_count;
end; $$;

create or replace function public.bus_cancel_booking(p_booking_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=(select auth.uid()); v_booking public.bus_bookings; v_trip public.bus_trips; v_promoted integer:=0;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 select * into v_booking from public.bus_bookings where id=p_booking_id for update;
 if not found then raise exception 'الحجز غير موجود'; end if;
 select * into v_trip from public.bus_trips where id=v_booking.trip_id for update;
 if v_booking.customer_id<>v_uid and v_trip.driver_id<>v_uid and not (select private.is_platform_admin()) then raise exception 'غير مصرح بإلغاء هذا الحجز'; end if;
 if v_booking.status<>'confirmed' then raise exception 'لا يمكن إلغاء هذا الحجز في حالته الحالية'; end if;
 update public.bus_bookings set status='cancelled',cancelled_at=now(),updated_at=now() where id=p_booking_id;
 if v_trip.status in ('open','full') then
  perform private.bus_refresh_trip_capacity(v_trip.id);
  if v_trip.boarding_closed_at is null then v_promoted:=private.promote_bus_waitlist(v_trip.id); end if;
 end if;
 return jsonb_build_object('ok',true,'promoted_count',v_promoted,'message',case when v_promoted>0 then 'تم إلغاء الحجز وتأكيد حجز مناسب تلقائيًا من قائمة الانتظار' else 'تم إلغاء الحجز وتحديث سعة الجزء من خط السير' end);
end; $$;

revoke all on function public.bus_route_segment_availability(uuid,uuid,uuid) from public,anon;
grant execute on function public.bus_route_segment_availability(uuid,uuid,uuid) to authenticated;
revoke all on function private.bus_segment_available_seats(uuid,integer,integer) from public,anon,authenticated;
revoke all on function private.bus_refresh_trip_capacity(uuid) from public,anon,authenticated;
