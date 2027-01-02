-- Keep a single lock order for bus operations: trip row, then booking row.
-- This prevents booking (trip -> booking lookup) from deadlocking with
-- cancellation / no-show (which previously locked booking -> trip).
-- Disposable CI replay only until the migration is explicitly approved for production.

create or replace function public.bus_cancel_booking(p_booking_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_trip_id uuid;
  v_booking public.bus_bookings;
  v_trip public.bus_trips;
  v_promoted integer := 0;
begin
  if v_uid is null then
    raise exception 'سجل الدخول أولاً';
  end if;

  -- Read the parent key without taking a row lock, then acquire locks
  -- consistently in trip -> booking order.
  select trip_id into v_trip_id
  from public.bus_bookings
  where id = p_booking_id;

  if v_trip_id is null then
    raise exception 'الحجز غير موجود';
  end if;

  select * into v_trip
  from public.bus_trips
  where id = v_trip_id
  for update;

  if not found then
    raise exception 'الرحلة المرتبطة بالحجز غير موجودة';
  end if;

  select * into v_booking
  from public.bus_bookings
  where id = p_booking_id
  for update;

  if not found or v_booking.trip_id <> v_trip_id then
    raise exception 'الحجز غير موجود أو تغيرت الرحلة المرتبطة به';
  end if;

  if v_booking.customer_id <> v_uid
     and v_trip.driver_id <> v_uid
     and not (select private.is_platform_admin()) then
    raise exception 'غير مصرح بإلغاء هذا الحجز';
  end if;

  if v_booking.status <> 'confirmed' then
    raise exception 'لا يمكن إلغاء هذا الحجز في حالته الحالية';
  end if;

  update public.bus_bookings
  set status = 'cancelled', cancelled_at = now(), updated_at = now()
  where id = p_booking_id;

  if v_trip.status in ('open','full') then
    perform private.bus_refresh_trip_capacity(v_trip_id);
    if v_trip.boarding_closed_at is null then
      v_promoted := private.promote_bus_waitlist(v_trip_id);
    end if;
  end if;

  return jsonb_build_object(
    'ok', true,
    'promoted_count', v_promoted,
    'message', case
      when v_promoted > 0 then 'تم إلغاء الحجز وتأكيد حجز مناسب تلقائيًا من قائمة الانتظار'
      else 'تم إلغاء الحجز وتحديث سعة الجزء من خط السير'
    end
  );
end;
$$;

create or replace function public.bus_set_booking_status(
  p_booking_id uuid,
  p_status text
)
returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_trip_id uuid;
  v_booking public.bus_bookings;
  v_trip public.bus_trips;
  v_promoted integer := 0;
begin
  if v_uid is null then
    raise exception 'سجل الدخول أولاً';
  end if;
  if p_status not in ('boarded','no_show') then
    raise exception 'الحالة المطلوبة غير مدعومة';
  end if;

  -- Match the booking RPC lock order: trip first, booking second.
  select trip_id into v_trip_id
  from public.bus_bookings
  where id = p_booking_id;

  if v_trip_id is null then
    raise exception 'الحجز غير موجود';
  end if;

  select * into v_trip
  from public.bus_trips
  where id = v_trip_id
  for update;

  if not found then
    raise exception 'الرحلة المرتبطة بالحجز غير موجودة';
  end if;

  select * into v_booking
  from public.bus_bookings
  where id = p_booking_id
  for update;

  if not found or v_booking.trip_id <> v_trip_id then
    raise exception 'الحجز غير موجود أو تغيرت الرحلة المرتبطة به';
  end if;

  if v_trip.driver_id <> v_uid
     and not (select private.is_platform_admin()) then
    raise exception 'هذا الحجز لا يتبع رحلتك';
  end if;
  if v_booking.status <> 'confirmed' then
    raise exception 'الحجز ليس في انتظار الصعود';
  end if;

  update public.bus_bookings
  set status = p_status,
      boarded_at = case when p_status = 'boarded' then now() else null end,
      updated_at = now()
  where id = p_booking_id;

  if p_status = 'no_show' and v_trip.status in ('open','full') then
    perform private.bus_refresh_trip_capacity(v_trip_id);
    if v_trip.boarding_closed_at is null then
      v_promoted := private.promote_bus_waitlist(v_trip_id);
    end if;
  end if;

  return jsonb_build_object(
    'ok', true,
    'promoted_count', v_promoted,
    'message', case
      when p_status = 'boarded' then 'تم تأكيد صعود الراكب'
      when v_promoted > 0 then 'تم تسجيل عدم الحضور وتأكيد حجز مناسب من قائمة الانتظار'
      else 'تم تسجيل عدم حضور الراكب'
    end
  );
end;
$$;
