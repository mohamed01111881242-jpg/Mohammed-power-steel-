
create table if not exists public.bus_dispatch_attempts (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bus_bookings(id) on delete cascade,
  trip_id uuid not null references public.bus_trips(id) on delete cascade,
  driver_id uuid not null references auth.users(id) on delete cascade,
  attempt_no integer not null check (attempt_no > 0),
  status text not null default 'offered' check (status in ('offered','accepted','rejected','expired','cancelled')),
  offered_at timestamptz not null default now(),
  expires_at timestamptz not null,
  responded_at timestamptz,
  created_at timestamptz not null default now(),
  unique (booking_id, attempt_no)
);
create index if not exists bus_dispatch_attempts_booking_status_idx
  on public.bus_dispatch_attempts (booking_id, status, attempt_no desc);
create index if not exists bus_dispatch_attempts_driver_status_idx
  on public.bus_dispatch_attempts (driver_id, status, expires_at);

alter table public.bus_dispatch_attempts enable row level security;
revoke all on public.bus_dispatch_attempts from anon, authenticated;
alter table public.bus_bookings drop constraint if exists bus_bookings_status_check;
alter table public.bus_bookings add constraint bus_bookings_status_check
  check (status = any (array['pending_driver','dispatch_failed','confirmed','boarded','cancelled','no_show']::text[]));

create or replace function private.bus_offer_next_driver(p_booking_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_booking public.bus_bookings;
  v_trip public.bus_trips;
  v_attempt_no integer;
begin
  select * into v_booking
  from public.bus_bookings
  where id = p_booking_id
  for update;

  if not found or v_booking.status <> 'pending_driver' then
    return false;
  end if;

  select t.* into v_trip
  from public.bus_trips t
  where t.route_id = v_booking.route_id
    and t.status = 'open'
    and t.boarding_closed_at is null
    and t.driver_id <> v_booking.customer_id
    and t.current_lat is not null
    and t.current_lng is not null
    and t.location_updated_at >= now() - interval '45 seconds'
    and private.bus_segment_available_seats(t.id, v_booking.pickup_stop_order, v_booking.dropoff_stop_order) >= v_booking.seats_count
    and not exists (
      select 1 from public.bus_dispatch_attempts a
      where a.booking_id = v_booking.id and a.trip_id = t.id
    )
  order by
    6371000 * 2 * asin(sqrt(
      power(sin(radians(t.current_lat - v_booking.pickup_lat) / 2), 2) +
      cos(radians(v_booking.pickup_lat)) * cos(radians(t.current_lat)) *
      power(sin(radians(t.current_lng - v_booking.pickup_lng) / 2), 2)
    )),
    t.location_updated_at desc
  for update of t skip locked
  limit 1;

  if not found then
    update public.bus_bookings
      set status = 'dispatch_failed', updated_at = now()
      where id = v_booking.id and status = 'pending_driver';
    insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
    values (
      v_booking.customer_id,
      'bus_dispatch_failed_' || v_booking.id::text,
      'delivery',
      'لم نعثر على عربية متاحة',
      'لم يقبل أي سائق مناسب طلبك حتى الآن. يمكنك المحاولة مرة أخرى بعد قليل.',
      './bus.html',
      jsonb_build_object('booking_id',v_booking.id,'status','dispatch_failed')
    )
    on conflict do nothing;
    return false;
  end if;

  select coalesce(max(attempt_no),0) + 1 into v_attempt_no
  from public.bus_dispatch_attempts
  where booking_id = v_booking.id;

  insert into public.bus_dispatch_attempts(booking_id,trip_id,driver_id,attempt_no,status,expires_at)
  values(v_booking.id,v_trip.id,v_trip.driver_id,v_attempt_no,'offered',now() + interval '15 seconds');

  update public.bus_bookings
    set trip_id = v_trip.id, updated_at = now()
    where id = v_booking.id;

  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values (
    v_trip.driver_id,
    'bus_dispatch_offer_' || v_booking.id::text || '_' || v_attempt_no::text,
    'delivery',
    'طلب ركاب جديد — مطلوب تأكيدك',
    v_booking.seats_count || ' راكب · الركوب: ' || v_booking.pickup_label || ' · النزول: ' || coalesce(v_booking.dropoff_label,'حسب المحطة المحددة') || '. أمامك 15 ثانية للقبول أو الرفض.',
    './bus.html#driver',
    jsonb_build_object('booking_id',v_booking.id,'trip_id',v_trip.id,'attempt_no',v_attempt_no,'expires_at',now() + interval '15 seconds')
  )
  on conflict do nothing;

  return true;
end;
$$;
revoke all on function private.bus_offer_next_driver(uuid) from public, anon, authenticated;

create or replace function public.bus_book_seats(
  p_trip_id uuid,
  p_seats_count integer,
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_pickup_label text,
  p_dropoff_lat double precision,
  p_dropoff_lng double precision,
  p_dropoff_label text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_trip public.bus_trips;
  v_booking public.bus_bookings;
  v_name text;
  v_phone text;
  v_total numeric(10,2);
  v_pick public.bus_route_stops;
  v_drop public.bus_route_stops;
  v_segment public.bus_route_segment_fares;
  v_offered boolean;
  v_attempt public.bus_dispatch_attempts;
  v_driver_name text;
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
  if not public.platform_feature_is_enabled('bus_service') then raise exception 'حجز الباصات متوقف مؤقتًا من الإدارة'; end if;
  if p_seats_count not between 1 and 8 or p_pickup_lat is null or p_pickup_lng is null or p_dropoff_lat is null or p_dropoff_lng is null
    or abs(p_pickup_lat)>90 or abs(p_pickup_lng)>180 or abs(p_dropoff_lat)>90 or abs(p_dropoff_lng)>180 then
    raise exception 'حدد محطة الركوب ومحطة النزول وعدد الركاب';
  end if;

  select * into v_trip from public.bus_trips where id=p_trip_id for share;
  if not found or v_trip.status <> 'open' or v_trip.boarding_closed_at is not null then
    raise exception 'الرحلة المختارة لم تعد متاحة لطلب الحجز';
  end if;
  if v_trip.driver_id=v_uid then raise exception 'لا يمكنك حجز مقعد في رحلتك'; end if;
  if v_trip.route_id is null then raise exception 'هذا الخط لم يتم تحديثه بالمحطات بعد؛ اختر رحلة أخرى'; end if;
  if exists (
    select 1 from public.bus_bookings
    where customer_id=v_uid and status in ('pending_driver','confirmed','boarded')
  ) then raise exception 'لديك طلب مواصلات أو حجز نشط بالفعل'; end if;

  v_pick := private.bus_nearest_route_stop(v_trip.route_id,p_pickup_lat,p_pickup_lng,array['boarding','both']);
  v_drop := private.bus_nearest_route_stop(v_trip.route_id,p_dropoff_lat,p_dropoff_lng,array['alighting','both']);
  if v_pick.id is null or 6371000*2*asin(sqrt(power(sin(radians(v_pick.lat-p_pickup_lat)/2),2)+cos(radians(p_pickup_lat))*cos(radians(v_pick.lat))*power(sin(radians(v_pick.lng-p_pickup_lng)/2),2)))>250 then
    raise exception 'اختر نقطة ركوب من محطات خط السير المعتمدة (حتى 250 متر من المحطة)';
  end if;
  if v_drop.id is null or 6371000*2*asin(sqrt(power(sin(radians(v_drop.lat-p_dropoff_lat)/2),2)+cos(radians(p_dropoff_lat))*cos(radians(v_drop.lat))*power(sin(radians(v_drop.lng-p_dropoff_lng)/2),2)))>250 then
    raise exception 'اختر نقطة نزول من محطات خط السير المعتمدة (حتى 250 متر من المحطة)';
  end if;
  if v_drop.stop_order<=v_pick.stop_order then raise exception 'محطة النزول يجب أن تأتي بعد محطة الركوب على نفس الاتجاه'; end if;

  select * into v_segment from public.bus_route_segment_fares
  where route_id=v_trip.route_id and from_stop_id=v_pick.id and to_stop_id=v_drop.id;
  if not found then raise exception 'سعر هذا الجزء من خط السير لم تعتمده الإدارة بعد'; end if;

  select coalesce(full_name,'عميل معارف'),phone into v_name,v_phone
  from public.profiles where id=v_uid;

  v_total := round(v_segment.fare_per_seat*p_seats_count+v_trip.booking_fee,2);
  insert into public.bus_bookings(
    trip_id,customer_id,customer_name,customer_phone,seats_count,
    pickup_lat,pickup_lng,pickup_label,dropoff_lat,dropoff_lng,dropoff_label,
    fare_per_seat,booking_fee,total_fare,route_id,pickup_stop_id,dropoff_stop_id,
    pickup_stop_order,dropoff_stop_order,status
  )
  values(
    v_trip.id,v_uid,coalesce(v_name,'عميل معارف'),v_phone,p_seats_count,
    v_pick.lat,v_pick.lng,v_pick.stop_name,v_drop.lat,v_drop.lng,v_drop.stop_name,
    v_segment.fare_per_seat,v_trip.booking_fee,v_total,v_trip.route_id,v_pick.id,v_drop.id,
    v_pick.stop_order,v_drop.stop_order,'pending_driver'
  )
  returning * into v_booking;

  v_offered := private.bus_offer_next_driver(v_booking.id);
  if not v_offered then
    return jsonb_build_object('ok',false,'booking_id',v_booking.id,'status','dispatch_failed','message','لم نعثر على سائق مناسب متاح الآن. لم يتم تأكيد أي حجز.');
  end if;

  select * into v_attempt from public.bus_dispatch_attempts
  where booking_id=v_booking.id and status='offered'
  order by attempt_no desc limit 1;
  select driver_name into v_driver_name from public.bus_trips where id=v_attempt.trip_id;

  return jsonb_build_object(
    'ok',true,'booking_id',v_booking.id,'status','pending_driver',
    'driver_name',v_driver_name,'expires_at',v_attempt.expires_at,
    'seats_requested',p_seats_count,'fare_per_seat',v_segment.fare_per_seat,
    'booking_fee',v_trip.booking_fee,'total_fare',v_total,
    'message','تم إرسال طلبك إلى أقرب سائق مناسب. انتظر تأكيده خلال 15 ثانية.'
  );
end;
$$;
revoke all on function public.bus_book_seats(uuid,integer,double precision,double precision,text,double precision,double precision,text) from public, anon;
grant execute on function public.bus_book_seats(uuid,integer,double precision,double precision,text,double precision,double precision,text) to authenticated;

create or replace function public.bus_get_my_dispatch_status(p_booking_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_booking public.bus_bookings;
  v_attempt public.bus_dispatch_attempts;
  v_trip public.bus_trips;
  v_offered boolean;
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
  select * into v_booking from public.bus_bookings
  where id=p_booking_id and customer_id=v_uid for update;
  if not found then raise exception 'طلب الحجز غير موجود'; end if;

  if v_booking.status='pending_driver' then
    select * into v_attempt from public.bus_dispatch_attempts
    where booking_id=v_booking.id and status='offered'
    order by attempt_no desc limit 1 for update;
    if found and v_attempt.expires_at<=now() then
      update public.bus_dispatch_attempts
        set status='expired',responded_at=now()
        where id=v_attempt.id and status='offered';
      v_offered := private.bus_offer_next_driver(v_booking.id);
    elsif not found then
      v_offered := private.bus_offer_next_driver(v_booking.id);
    end if;
    select * into v_booking from public.bus_bookings where id=p_booking_id;
    select * into v_attempt from public.bus_dispatch_attempts
      where booking_id=v_booking.id and status='offered' order by attempt_no desc limit 1;
  end if;

  select * into v_trip from public.bus_trips where id=v_booking.trip_id;
  return jsonb_build_object(
    'booking_id',v_booking.id,'status',v_booking.status,
    'driver_name',case when v_booking.status='confirmed' then v_trip.driver_name else null end,
    'vehicle_type',case when v_booking.status='confirmed' then v_trip.vehicle_type else null end,
    'plate_number',case when v_booking.status='confirmed' then v_trip.plate_number else null end,
    'attempt_no',v_attempt.attempt_no,'expires_at',v_attempt.expires_at,
    'message',case
      when v_booking.status='confirmed' then 'وافق السائق وتم تأكيد حجزك.'
      when v_booking.status='pending_driver' then 'طلبك مع السائق الأقرب. لو انتهت المهلة هينتقل تلقائيًا للسائق التالي.'
      when v_booking.status='dispatch_failed' then 'لم يقبل أي سائق مناسب طلبك حتى الآن.'
      when v_booking.status='cancelled' then 'تم إلغاء طلب الحجز.'
      else 'حالة الطلب: '||v_booking.status
    end
  );
end;
$$;
revoke all on function public.bus_get_my_dispatch_status(uuid) from public, anon;
grant execute on function public.bus_get_my_dispatch_status(uuid) to authenticated;

create or replace function public.bus_driver_respond_to_dispatch(p_attempt_id uuid,p_accept boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_attempt public.bus_dispatch_attempts;
  v_booking public.bus_bookings;
  v_trip public.bus_trips;
  v_available integer;
  v_offered boolean;
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
  select * into v_attempt from public.bus_dispatch_attempts where id=p_attempt_id for update;
  if not found or v_attempt.driver_id<>v_uid then raise exception 'طلب التوجيه لا يتبع حسابك'; end if;
  if v_attempt.status<>'offered' then raise exception 'انتهت صلاحية هذا العرض أو تم التعامل معه بالفعل'; end if;
  select * into v_booking from public.bus_bookings where id=v_attempt.booking_id for update;
  if not found or v_booking.status<>'pending_driver' then raise exception 'طلب الراكب لم يعد نشطًا'; end if;
  select * into v_trip from public.bus_trips where id=v_attempt.trip_id for update;

  if v_attempt.expires_at<=now() then
    update public.bus_dispatch_attempts set status='expired',responded_at=now() where id=v_attempt.id;
    v_offered := private.bus_offer_next_driver(v_booking.id);
    return jsonb_build_object('ok',false,'forwarded',v_offered,'message','انتهت مهلة الرد وتم تحويل الطلب تلقائيًا.');
  end if;

  if not p_accept then
    update public.bus_dispatch_attempts set status='rejected',responded_at=now() where id=v_attempt.id;
    v_offered := private.bus_offer_next_driver(v_booking.id);
    return jsonb_build_object('ok',true,'accepted',false,'forwarded',v_offered,'message','تم رفض الطلب وتحويله للسائق التالي.');
  end if;

  v_available := private.bus_segment_available_seats(v_trip.id,v_booking.pickup_stop_order,v_booking.dropoff_stop_order);
  if v_trip.status<>'open' or v_trip.boarding_closed_at is not null
    or v_trip.location_updated_at < now()-interval '45 seconds'
    or v_available < v_booking.seats_count then
    update public.bus_dispatch_attempts set status='rejected',responded_at=now() where id=v_attempt.id;
    v_offered := private.bus_offer_next_driver(v_booking.id);
    return jsonb_build_object('ok',false,'accepted',false,'forwarded',v_offered,'message','العربية لم تعد مناسبة أو المقاعد غير كافية. تم تحويل الطلب للسائق التالي.');
  end if;

  update public.bus_dispatch_attempts set status='accepted',responded_at=now() where id=v_attempt.id;
  update public.bus_bookings set status='confirmed',updated_at=now() where id=v_booking.id and status='pending_driver';

  perform private.bus_refresh_trip_capacity(v_trip.id);

  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(
    v_booking.customer_id,
    'bus_booking_confirmed_'||v_booking.id::text,
    'delivery',
    'تم قبول حجز المواصلات',
    v_trip.driver_name||' وافق على طلبك. العربية: '||v_trip.plate_number||' · الركوب: '||v_booking.pickup_label||' · النزول: '||v_booking.dropoff_label,
    './bus.html',
    jsonb_build_object('booking_id',v_booking.id,'trip_id',v_trip.id,'status','confirmed')
  )
  on conflict do nothing;

  return jsonb_build_object('ok',true,'accepted',true,'booking_id',v_booking.id,'message','تم قبول الطلب وتأكيد الحجز.');
end;
$$;
revoke all on function public.bus_driver_respond_to_dispatch(uuid,boolean) from public, anon;
grant execute on function public.bus_driver_respond_to_dispatch(uuid,boolean) to authenticated;

create or replace function public.bus_cancel_booking(p_booking_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_booking public.bus_bookings;
  v_trip public.bus_trips;
  v_promoted integer := 0;
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
  select * into v_booking from public.bus_bookings where id=p_booking_id for update;
  if not found then raise exception 'الحجز غير موجود'; end if;
  select * into v_trip from public.bus_trips where id=v_booking.trip_id for update;
  if v_booking.customer_id<>v_uid and v_trip.driver_id<>v_uid and not (select private.is_platform_admin()) then
    raise exception 'غير مصرح بإلغاء هذا الحجز';
  end if;

  if v_booking.status='pending_driver' then
    update public.bus_dispatch_attempts set status='cancelled',responded_at=now()
      where booking_id=v_booking.id and status='offered';
    update public.bus_bookings set status='cancelled',cancelled_at=now(),updated_at=now()
      where id=v_booking.id;
    return jsonb_build_object('ok',true,'message','تم إلغاء طلب الحجز وإيقاف التوجيه.');
  end if;

  if v_booking.status<>'confirmed' then raise exception 'لا يمكن إلغاء هذا الحجز في حالته الحالية'; end if;
  update public.bus_bookings set status='cancelled',cancelled_at=now(),updated_at=now() where id=p_booking_id;
  if v_trip.status in ('open','full') then
    perform private.bus_refresh_trip_capacity(v_trip.id);
    if v_trip.boarding_closed_at is null then v_promoted:=private.promote_bus_waitlist(v_trip.id); end if;
  end if;
  return jsonb_build_object('ok',true,'promoted_count',v_promoted,'message','تم إلغاء الحجز وتحديث سعة الجزء من خط السير.');
end;
$$;
revoke all on function public.bus_cancel_booking(uuid) from public, anon;
grant execute on function public.bus_cancel_booking(uuid) to authenticated;

create or replace function public.bus_start_trip(
  p_lat double precision,p_lng double precision,p_accuracy_m double precision,
  p_route_label text,p_available_seats integer,p_fare_rule_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_driver public.bus_driver_profiles;
  v_trip public.bus_trips;
  v_fare public.bus_fare_rules;
  v_route public.bus_routes;
  v_commission numeric(5,2);
  v_stops integer;
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
  if not public.platform_feature_is_enabled('bus_service') then raise exception 'تشغيل رحلات الباصات متوقف مؤقتًا من الإدارة'; end if;
  if p_lat is null or p_lng is null or abs(p_lat)>90 or abs(p_lng)>180 then raise exception 'موقع السيارة غير صالح'; end if;
  select * into v_driver from public.bus_driver_profiles where user_id=v_uid for update;
  if not found or v_driver.approval_status<>'approved' or not v_driver.is_active then raise exception 'حساب السائق لم يعتمد أو موقوف من الإدارة'; end if;
  select * into v_fare from public.bus_fare_rules where id=p_fare_rule_id and is_active for share;
  if not found or v_fare.service_area<>v_driver.service_area or v_fare.vehicle_type<>v_driver.vehicle_type then
    raise exception 'الخط المختار غير معتمد لنوع عربيتك أو منطقة تشغيلك';
  end if;
  select * into v_route from public.bus_routes where fare_rule_id=v_fare.id and is_active for share;
  if not found then raise exception 'خط السير لم يتم إعداده واعتماده من الإدارة بعد'; end if;
  select count(*) into v_stops from public.bus_route_stops where route_id=v_route.id and is_active;
  if v_stops<2 then raise exception 'خط السير يحتاج محطتي بداية ونهاية على الأقل'; end if;
  if exists(select 1 from public.bus_trips where driver_id=v_uid and status in ('open','full')) then
    raise exception 'لديك رحلة مفتوحة بالفعل';
  end if;
  select platform_commission_percent into v_commission from public.bus_platform_settings where id=true;
  insert into public.bus_trips(
    driver_id,driver_name,service_area,route_label,vehicle_type,plate_number,
    total_seats,available_seats,current_lat,current_lng,location_accuracy_m,location_updated_at,
    fare_rule_id,fare_per_seat,booking_fee,platform_commission_percent,route_id,route_capacity_seats
  )
  values(
    v_uid,v_driver.full_name,v_driver.service_area,
    coalesce(v_route.route_group_name,v_route.route_name)||' · '||
      case when v_route.direction='return' then 'عودة' else 'ذهاب' end||' · '||v_route.route_name,
    v_driver.vehicle_type,v_driver.plate_number,v_driver.vehicle_seats,v_driver.vehicle_seats,
    p_lat,p_lng,p_accuracy_m,now(),v_fare.id,v_fare.fare_per_seat,v_fare.booking_fee,
    v_commission,v_route.id,v_driver.vehicle_seats
  )
  returning * into v_trip;
  return jsonb_build_object(
    'ok',true,'trip_id',v_trip.id,'available_seats',v_trip.available_seats,
    'status',v_trip.status,'fare_per_seat',v_trip.fare_per_seat,'booking_fee',v_trip.booking_fee,
    'platform_commission_percent',v_trip.platform_commission_percent,
    'route_id',v_route.id,'route_capacity_seats',v_trip.route_capacity_seats
  );
end;
$$;
revoke all on function public.bus_start_trip(double precision,double precision,double precision,text,integer,uuid) from public, anon;
grant execute on function public.bus_start_trip(double precision,double precision,double precision,text,integer,uuid) to authenticated;

comment on table public.bus_dispatch_attempts is
  'Sequential one-driver-at-a-time acceptance offers for bus bookings. Offer timeout defaults to 15 seconds.';
