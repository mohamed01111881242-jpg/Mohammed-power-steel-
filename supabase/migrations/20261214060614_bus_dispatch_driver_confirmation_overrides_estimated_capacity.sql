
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
  select * into v_booking from public.bus_bookings where id=p_booking_id for update;
  if not found or v_booking.status <> 'pending_driver' then return false; end if;

  select t.* into v_trip
  from public.bus_trips t
  where t.route_id = v_booking.route_id
    and t.status in ('open','full')
    and t.boarding_closed_at is null
    and t.driver_id <> v_booking.customer_id
    and t.current_lat is not null
    and t.current_lng is not null
    and t.location_updated_at >= now() - interval '45 seconds'
    and not exists (
      select 1 from public.bus_dispatch_attempts a
      where a.booking_id=v_booking.id and a.trip_id=t.id
    )
  order by
    6371000 * 2 * asin(sqrt(
      power(sin(radians(t.current_lat-v_booking.pickup_lat)/2),2) +
      cos(radians(v_booking.pickup_lat))*cos(radians(t.current_lat))*
      power(sin(radians(t.current_lng-v_booking.pickup_lng)/2),2)
    )),
    t.location_updated_at desc
  for update of t skip locked
  limit 1;

  if not found then
    update public.bus_bookings set status='dispatch_failed',updated_at=now()
      where id=v_booking.id and status='pending_driver';
    insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
    values(v_booking.customer_id,'bus_dispatch_failed_'||v_booking.id::text,'delivery',
      'لم نعثر على عربية مناسبة','لم يقبل أي سائق مناسب طلبك حتى الآن. يمكنك المحاولة مرة أخرى بعد قليل.',
      './bus.html',jsonb_build_object('booking_id',v_booking.id,'status','dispatch_failed'))
    on conflict do nothing;
    return false;
  end if;

  select coalesce(max(attempt_no),0)+1 into v_attempt_no
  from public.bus_dispatch_attempts where booking_id=v_booking.id;

  insert into public.bus_dispatch_attempts(booking_id,trip_id,driver_id,attempt_no,status,expires_at)
  values(v_booking.id,v_trip.id,v_trip.driver_id,v_attempt_no,'offered',now()+interval '15 seconds');

  update public.bus_bookings set trip_id=v_trip.id,updated_at=now() where id=v_booking.id;

  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(v_trip.driver_id,'bus_dispatch_offer_'||v_booking.id::text||'_'||v_attempt_no::text,'delivery',
    'طلب ركاب جديد — مطلوب تأكيدك',
    v_booking.seats_count||' راكب · الركوب: '||v_booking.pickup_label||' · النزول: '||
      coalesce(v_booking.dropoff_label,'حسب المحطة المحددة')||
      '. راجع المقاعد الفعلية في العربية واقبل أو ارفض خلال 15 ثانية.',
    './bus.html#driver',
    jsonb_build_object('booking_id',v_booking.id,'trip_id',v_trip.id,'attempt_no',v_attempt_no,'expires_at',now()+interval '15 seconds'))
  on conflict do nothing;
  return true;
end;
$$;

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

  if v_trip.status not in ('open','full') or v_trip.boarding_closed_at is not null
    or v_trip.location_updated_at < now()-interval '45 seconds' then
    update public.bus_dispatch_attempts set status='rejected',responded_at=now() where id=v_attempt.id;
    v_offered := private.bus_offer_next_driver(v_booking.id);
    return jsonb_build_object('ok',false,'accepted',false,'forwarded',v_offered,
      'message','الرحلة لم تعد نشطة أو موقع العربية قديم. تم تحويل الطلب للسائق التالي.');
  end if;

  update public.bus_dispatch_attempts set status='accepted',responded_at=now() where id=v_attempt.id;
  update public.bus_bookings set status='confirmed',updated_at=now()
    where id=v_booking.id and status='pending_driver';
  perform private.bus_refresh_trip_capacity(v_trip.id);

  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(v_booking.customer_id,'bus_booking_confirmed_'||v_booking.id::text,'delivery',
    'تم قبول حجز المواصلات',
    v_trip.driver_name||' وافق على طلبك. العربية: '||v_trip.plate_number||
      ' · الركوب: '||v_booking.pickup_label||' · النزول: '||v_booking.dropoff_label,
    './bus.html',jsonb_build_object('booking_id',v_booking.id,'trip_id',v_trip.id,'status','confirmed'))
  on conflict do nothing;

  return jsonb_build_object('ok',true,'accepted',true,'booking_id',v_booking.id,
    'message','تم قبول الطلب وتأكيد الحجز. تم اعتماد المقاعد بناءً على تأكيدك الفعلي.');
end;
$$;
revoke all on function public.bus_driver_respond_to_dispatch(uuid,boolean) from public, anon;
grant execute on function public.bus_driver_respond_to_dispatch(uuid,boolean) to authenticated;

do $$
declare v_def text;
begin
  select pg_get_functiondef('public.bus_book_seats(uuid,integer,double precision,double precision,text,double precision,double precision,text)'::regprocedure) into v_def;
  v_def := replace(v_def, 'v_trip.status <> ''open''', 'v_trip.status not in (''open'',''full'')');
  execute v_def;
end $$;
