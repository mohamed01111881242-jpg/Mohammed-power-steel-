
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
  v_original_fare_rule_id uuid;
begin
  select * into v_booking
  from public.bus_bookings
  where id=p_booking_id
  for update;

  if not found or v_booking.status <> 'pending_driver' then
    return false;
  end if;

  select fare_rule_id into v_original_fare_rule_id
  from public.bus_trips
  where id=v_booking.trip_id;

  select t.* into v_trip
  from public.bus_trips t
  where t.route_id = v_booking.route_id
    and t.fare_rule_id = v_original_fare_rule_id
    and t.booking_fee = v_booking.booking_fee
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
    update public.bus_bookings
      set status='dispatch_failed',updated_at=now()
      where id=v_booking.id and status='pending_driver';
    insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
    values(v_booking.customer_id,'bus_dispatch_failed_'||v_booking.id::text,'delivery',
      'لم نعثر على عربية مناسبة','لم يقبل أي سائق مناسب طلبك حتى الآن. يمكنك المحاولة مرة أخرى بعد قليل.',
      './bus.html',jsonb_build_object('booking_id',v_booking.id,'status','dispatch_failed'))
    on conflict do nothing;
    return false;
  end if;

  select coalesce(max(attempt_no),0)+1 into v_attempt_no
  from public.bus_dispatch_attempts
  where booking_id=v_booking.id;

  insert into public.bus_dispatch_attempts(booking_id,trip_id,driver_id,attempt_no,status,expires_at)
  values(v_booking.id,v_trip.id,v_trip.driver_id,v_attempt_no,'offered',now()+interval '15 seconds');

  update public.bus_bookings
    set trip_id=v_trip.id,updated_at=now()
    where id=v_booking.id;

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
