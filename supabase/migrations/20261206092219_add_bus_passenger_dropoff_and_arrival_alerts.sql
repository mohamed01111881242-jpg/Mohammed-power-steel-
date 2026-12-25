
alter table public.bus_bookings
 add column if not exists dropoff_lat double precision,
 add column if not exists dropoff_lng double precision,
 add column if not exists dropoff_label text,
 add column if not exists dropoff_alerted_at timestamptz;

alter table public.bus_waitlist
 add column if not exists dropoff_lat double precision,
 add column if not exists dropoff_lng double precision,
 add column if not exists dropoff_label text;

alter table public.bus_bookings
 drop constraint if exists bus_bookings_dropoff_coordinates_valid;
alter table public.bus_bookings
 add constraint bus_bookings_dropoff_coordinates_valid
 check ((dropoff_lat is null and dropoff_lng is null) or
 (dropoff_lat between -90 and 90 and dropoff_lng between -180 and 180));

alter table public.bus_waitlist
 drop constraint if exists bus_waitlist_dropoff_coordinates_valid;
alter table public.bus_waitlist
 add constraint bus_waitlist_dropoff_coordinates_valid
 check ((dropoff_lat is null and dropoff_lng is null) or
 (dropoff_lat between -90 and 90 and dropoff_lng between -180 and 180));

drop function if exists public.bus_book_seats(uuid,integer,double precision,double precision,text);
create function public.bus_book_seats(
 p_trip_id uuid,p_seats_count integer,p_pickup_lat double precision,p_pickup_lng double precision,
 p_pickup_label text,p_dropoff_lat double precision,p_dropoff_lng double precision,p_dropoff_label text
) returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_uid uuid:=(select auth.uid());v_trip public.bus_trips;v_booking public.bus_bookings;
 v_name text;v_phone text;v_total numeric(10,2);
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if not public.platform_feature_is_enabled('bus_service') then raise exception 'حجز الباصات متوقف مؤقتًا من الإدارة'; end if;
 if p_seats_count not between 1 and 8 or p_pickup_lat is null or p_pickup_lng is null or
 p_dropoff_lat is null or p_dropoff_lng is null or abs(p_pickup_lat)>90 or abs(p_pickup_lng)>180 or
 abs(p_dropoff_lat)>90 or abs(p_dropoff_lng)>180 or nullif(trim(p_dropoff_label),'') is null then
  raise exception 'حدد مكان الركوب ومكان النزول وعدد المقاعد';
 end if;
 if 6371000*2*asin(sqrt(
  power(sin(radians(p_dropoff_lat-p_pickup_lat)/2),2)+
  cos(radians(p_pickup_lat))*cos(radians(p_dropoff_lat))*power(sin(radians(p_dropoff_lng-p_pickup_lng)/2),2)
 ))<100 then raise exception 'نقطة النزول قريبة جدًا من نقطة الركوب؛ راجع الاختيار'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found or v_trip.status<>'open' or v_trip.available_seats<p_seats_count then raise exception 'المقاعد المطلوبة لم تعد متاحة'; end if;
 if v_trip.driver_id=v_uid then raise exception 'لا يمكنك حجز مقعد في رحلتك'; end if;
 if v_trip.fare_per_seat is null then raise exception 'السعر غير محدد لهذه الرحلة؛ تواصل مع الإدارة'; end if;
 if exists(select 1 from public.bus_bookings where trip_id=p_trip_id and customer_id=v_uid and status in ('confirmed','boarded')) then raise exception 'لديك حجز نشط بالفعل في هذه الرحلة'; end if;
 select coalesce(full_name,'عميل معارف'),phone into v_name,v_phone from public.profiles where id=v_uid;
 v_total:=round(v_trip.fare_per_seat*p_seats_count+v_trip.booking_fee,2);
 insert into public.bus_bookings(trip_id,customer_id,customer_name,customer_phone,seats_count,
 pickup_lat,pickup_lng,pickup_label,dropoff_lat,dropoff_lng,dropoff_label,
 fare_per_seat,booking_fee,total_fare)
 values(p_trip_id,v_uid,coalesce(v_name,'عميل معارف'),v_phone,p_seats_count,
 p_pickup_lat,p_pickup_lng,coalesce(nullif(trim(p_pickup_label),''),'موقع محدد على الخريطة'),
 p_dropoff_lat,p_dropoff_lng,trim(p_dropoff_label),
 v_trip.fare_per_seat,v_trip.booking_fee,v_total) returning * into v_booking;
 update public.bus_trips set available_seats=available_seats-p_seats_count,
 status=case when available_seats-p_seats_count=0 then 'full' else 'open' end,updated_at=now()
 where id=p_trip_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_trip.driver_id,'bus_new_booking_'||v_booking.id::text,'delivery','حجز جديد في رحلتك',
 v_name||' حجز '||p_seats_count||' مقعد. الركوب: '||coalesce(v_booking.pickup_label,'')||
 ' — النزول: '||v_booking.dropoff_label||' — الإجمالي '||v_total||' جنيه.',
 './bus.html#driver',jsonb_build_object('trip_id',p_trip_id,'booking_id',v_booking.id,
 'dropoff_label',v_booking.dropoff_label,'total_fare',v_total));
 return jsonb_build_object('ok',true,'booking_id',v_booking.id,'seats_reserved',p_seats_count,
 'fare_per_seat',v_trip.fare_per_seat,'booking_fee',v_trip.booking_fee,'total_fare',v_total,
 'message','تم تأكيد الحجز وتسجيل مكان النزول. الإجمالي '||v_total||' جنيه');
end;$function$;

drop function if exists public.bus_join_waitlist(uuid,integer,double precision,double precision,text);
create function public.bus_join_waitlist(
 p_trip_id uuid,p_seats_count integer,p_pickup_lat double precision,p_pickup_lng double precision,
 p_pickup_label text,p_dropoff_lat double precision,p_dropoff_lng double precision,p_dropoff_label text
) returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_uid uuid:=(select auth.uid());v_trip public.bus_trips;v_name text;v_phone text;v_id uuid;v_total numeric(10,2);
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if not public.platform_feature_is_enabled('bus_service') then raise exception 'حجز الباصات متوقف مؤقتًا من الإدارة'; end if;
 if p_seats_count not between 1 and 8 or p_pickup_lat is null or p_pickup_lng is null or
 p_dropoff_lat is null or p_dropoff_lng is null or abs(p_pickup_lat)>90 or abs(p_pickup_lng)>180 or
 abs(p_dropoff_lat)>90 or abs(p_dropoff_lng)>180 or nullif(trim(p_dropoff_label),'') is null then
  raise exception 'حدد مكان الركوب ومكان النزول وعدد المقاعد';
 end if;
 if 6371000*2*asin(sqrt(
  power(sin(radians(p_dropoff_lat-p_pickup_lat)/2),2)+
  cos(radians(p_pickup_lat))*cos(radians(p_dropoff_lat))*power(sin(radians(p_dropoff_lng-pickup_lng)/2),2)
 ))<100 then raise exception 'نقطة النزول قريبة جدًا من نقطة الركوب؛ راجع الاختيار'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found or v_trip.status not in ('open','full') then raise exception 'الرحلة لم تعد متاحة'; end if;
 if v_trip.driver_id=v_uid then raise exception 'لا يمكنك الانضمام لقائمة انتظار رحلتك'; end if;
 if v_trip.available_seats>=p_seats_count and v_trip.status='open' then raise exception 'توجد مقاعد متاحة الآن، احجز مباشرة'; end if;
 if v_trip.fare_per_seat is null then raise exception 'السعر غير محدد لهذه الرحلة'; end if;
 if exists(select 1 from public.bus_bookings where trip_id=p_trip_id and customer_id=v_uid and status in ('confirmed','boarded')) then raise exception 'لديك حجز نشط بالفعل'; end if;
 if exists(select 1 from public.bus_waitlist where trip_id=p_trip_id and customer_id=v_uid and status='waiting') then raise exception 'أنت بالفعل في قائمة الانتظار لهذه الرحلة'; end if;
 select coalesce(full_name,'عميل معارف'),phone into v_name,v_phone from public.profiles where id=v_uid;
 v_total:=round(v_trip.fare_per_seat*p_seats_count+v_trip.booking_fee,2);
 insert into public.bus_waitlist(trip_id,customer_id,customer_name,customer_phone,seats_count,
 pickup_lat,pickup_lng,pickup_label,dropoff_lat,dropoff_lng,dropoff_label,
 fare_per_seat,booking_fee,total_fare)
 values(p_trip_id,v_uid,coalesce(v_name,'عميل معارف'),v_phone,p_seats_count,
 p_pickup_lat,p_pickup_lng,coalesce(nullif(trim(p_pickup_label),''),'موقع محدد على الخريطة'),
 p_dropoff_lat,p_dropoff_lng,trim(p_dropoff_label),v_trip.fare_per_seat,v_trip.booking_fee,v_total)
 returning id into v_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_uid,'bus_waitlist_joined_'||v_id::text,'delivery','تمت إضافتك لقائمة انتظار الباص',
 'الركوب: '||coalesce(nullif(trim(p_pickup_label),''),'نقطة محددة')||' — النزول: '||trim(p_dropoff_label)||
 '. الأجرة المقدرة '||v_total||' جنيه. لن يتم تحصيلها إلا بعد تأكيد الحجز.',
 './bus.html',jsonb_build_object('trip_id',p_trip_id,'waitlist_id',v_id,'total_fare',v_total));
 return jsonb_build_object('ok',true,'waitlist_id',v_id,'total_fare',v_total,
 'message','تمت إضافتك لقائمة الانتظار مع حفظ مكان النزول. الأجرة المتوقعة '||v_total||' جنيه.');
end;$function$;

create or replace function public.bus_cancel_booking(p_booking_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_uid uuid:=(select auth.uid());v_booking public.bus_bookings;v_trip public.bus_trips;
 v_wait public.bus_waitlist;v_promoted integer:=0;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 select * into v_booking from public.bus_bookings where id=p_booking_id for update;
 if not found then raise exception 'الحجز غير موجود'; end if;
 select * into v_trip from public.bus_trips where id=v_booking.trip_id for update;
 if v_booking.customer_id<>v_uid and v_trip.driver_id<>v_uid and not (select private.is_platform_admin()) then raise exception 'غير مصرح بإلغاء هذا الحجز'; end if;
 if v_booking.status<>'confirmed' then raise exception 'لا يمكن إلغاء هذا الحجز في حالته الحالية'; end if;
 update public.bus_bookings set status='cancelled',cancelled_at=now(),updated_at=now() where id=p_booking_id;
 if v_trip.status in ('open','full') then
  update public.bus_trips set available_seats=least(total_seats,available_seats+v_booking.seats_count),status='open',updated_at=now()
  where id=v_trip.id returning * into v_trip;
  loop
   select * into v_wait from public.bus_waitlist where trip_id=v_trip.id and status='waiting'
   and seats_count<=v_trip.available_seats order by created_at,id limit 1 for update skip locked;
   exit when not found;
   insert into public.bus_bookings(trip_id,customer_id,customer_name,customer_phone,seats_count,
    pickup_lat,pickup_lng,pickup_label,dropoff_lat,dropoff_lng,dropoff_label,
    fare_per_seat,booking_fee,total_fare)
   values(v_trip.id,v_wait.customer_id,v_wait.customer_name,v_wait.customer_phone,v_wait.seats_count,
    v_wait.pickup_lat,v_wait.pickup_lng,v_wait.pickup_label,v_wait.dropoff_lat,v_wait.dropoff_lng,v_wait.dropoff_label,
    v_wait.fare_per_seat,v_wait.booking_fee,v_wait.total_fare);
   update public.bus_waitlist set status='promoted',updated_at=now() where id=v_wait.id;
   update public.bus_trips set available_seats=available_seats-v_wait.seats_count,
    status=case when available_seats-v_wait.seats_count=0 then 'full' else 'open' end,updated_at=now()
   where id=v_trip.id returning * into v_trip;
   insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
   values(v_wait.customer_id,'bus_waitlist_promoted_'||v_wait.id::text,'delivery','اتأكد حجزك في الباص',
    'تم تأكيد حجزك تلقائيًا. نقطة النزول: '||coalesce(v_wait.dropoff_label,'غير محددة')||
    '. إجمالي الأجرة '||coalesce(v_wait.total_fare,0)||' جنيه.','./bus.html',
    jsonb_build_object('trip_id',v_trip.id,'waitlist_id',v_wait.id,'dropoff_label',v_wait.dropoff_label,'total_fare',v_wait.total_fare));
   v_promoted:=v_promoted+1;
  end loop;
 end if;
 return jsonb_build_object('ok',true,'promoted_count',v_promoted,
 'message',case when v_promoted>0 then 'تم إلغاء الحجز وتأكيد حجز تلقائي من قائمة الانتظار' else 'تم إلغاء الحجز وتحديث المقاعد المتاحة' end);
end;$function$;

create or replace function public.bus_update_driver_location(
 p_trip_id uuid,p_lat double precision,p_lng double precision,p_accuracy_m double precision default null
) returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_uid uuid:=(select auth.uid());v_booking record;v_alerts integer:=0;v_distance_m double precision;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_lat is null or p_lng is null or abs(p_lat)>90 or abs(p_lng)>180 then raise exception 'إحداثيات الموقع غير صالحة'; end if;
 update public.bus_trips set current_lat=p_lat,current_lng=p_lng,location_accuracy_m=p_accuracy_m,
 location_updated_at=now(),updated_at=now()
 where id=p_trip_id and driver_id=v_uid and status in ('open','full');
 if not found then raise exception 'الرحلة غير نشطة أو لا تخص حسابك'; end if;
 for v_booking in
  select b.id,b.customer_id,b.customer_name,b.dropoff_label,b.dropoff_lat,b.dropoff_lng
  from public.bus_bookings b where b.trip_id=p_trip_id and b.status='boarded'
  and b.dropoff_alerted_at is null and b.dropoff_lat is not null and b.dropoff_lng is not null
  for update skip locked
 loop
  v_distance_m:=6371000*2*asin(sqrt(
   power(sin(radians(v_booking.dropoff_lat-p_lat)/2),2)+
   cos(radians(p_lat))*cos(radians(v_booking.dropoff_lat))*
   power(sin(radians(v_booking.dropoff_lng-p_lng)/2),2)
  ));
  if v_distance_m<=300 then
   insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
   values
   (v_uid,'bus_dropoff_driver_'||v_booking.id::text,'delivery','تنبيه نزول راكب',
    'اقتربت من نقطة نزول الراكب '||v_booking.customer_name||' — '||v_booking.dropoff_label||'. تبقى نحو 300 متر.',
    './bus.html#driver',jsonb_build_object('trip_id',p_trip_id,'booking_id',v_booking.id,'distance_m',round(v_distance_m))),
   (v_booking.customer_id,'bus_dropoff_rider_'||v_booking.id::text,'delivery','اقتربت من وجهتك',
    'الباص اقترب من نقطة نزولك: '||v_booking.dropoff_label||'. استعد للنزول بأمان.',
    './bus.html',jsonb_build_object('trip_id',p_trip_id,'booking_id',v_booking.id,'distance_m',round(v_distance_m)));
   update public.bus_bookings set dropoff_alerted_at=now(),updated_at=now() where id=v_booking.id;
   v_alerts:=v_alerts+1;
  end if;
 end loop;
 return jsonb_build_object('ok',true,'updated_at',now(),'dropoff_alerts_sent',v_alerts);
end;$function$;
