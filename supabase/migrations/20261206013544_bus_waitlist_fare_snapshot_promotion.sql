create or replace function public.bus_cancel_booking(p_booking_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=(select auth.uid()); v_booking public.bus_bookings; v_trip public.bus_trips; v_wait public.bus_waitlist; v_promoted integer:=0;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 select * into v_booking from public.bus_bookings where id=p_booking_id for update;
 if not found then raise exception 'الحجز غير موجود'; end if;
 select * into v_trip from public.bus_trips where id=v_booking.trip_id for update;
 if v_booking.customer_id<>v_uid and v_trip.driver_id<>v_uid and not (select private.is_platform_admin()) then raise exception 'غير مصرح بإلغاء هذا الحجز'; end if;
 if v_booking.status<>'confirmed' then raise exception 'لا يمكن إلغاء هذا الحجز في حالته الحالية'; end if;
 update public.bus_bookings set status='cancelled',cancelled_at=now(),updated_at=now() where id=p_booking_id;
 if v_trip.status in ('open','full') then
  update public.bus_trips set available_seats=least(total_seats,available_seats+v_booking.seats_count),status='open',updated_at=now() where id=v_trip.id returning * into v_trip;
  loop
   select * into v_wait from public.bus_waitlist where trip_id=v_trip.id and status='waiting' and seats_count<=v_trip.available_seats order by created_at,id limit 1 for update skip locked;
   exit when not found;
   insert into public.bus_bookings(trip_id,customer_id,customer_name,customer_phone,seats_count,pickup_lat,pickup_lng,pickup_label,fare_per_seat,booking_fee,total_fare)
   values(v_trip.id,v_wait.customer_id,v_wait.customer_name,v_wait.customer_phone,v_wait.seats_count,v_wait.pickup_lat,v_wait.pickup_lng,v_wait.pickup_label,v_wait.fare_per_seat,v_wait.booking_fee,v_wait.total_fare);
   update public.bus_waitlist set status='promoted',updated_at=now() where id=v_wait.id;
   update public.bus_trips set available_seats=available_seats-v_wait.seats_count,status=case when available_seats-v_wait.seats_count=0 then 'full' else 'open' end,updated_at=now() where id=v_trip.id returning * into v_trip;
   insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
   values(v_wait.customer_id,'bus_waitlist_promoted_'||v_wait.id::text,'delivery','اتأكد حجزك في الباص','تم تأكيد حجزك تلقائيًا. إجمالي الأجرة '||coalesce(v_wait.total_fare,0)||' جنيه.','./bus.html',jsonb_build_object('trip_id',v_trip.id,'waitlist_id',v_wait.id,'total_fare',v_wait.total_fare));
   v_promoted:=v_promoted+1;
  end loop;
 end if;
 return jsonb_build_object('ok',true,'promoted_count',v_promoted,'message',case when v_promoted>0 then 'تم إلغاء الحجز وتأكيد حجز تلقائي من قائمة الانتظار' else 'تم إلغاء الحجز وتحديث المقاعد المتاحة' end);
end; $$;
revoke all on function public.bus_cancel_booking(uuid) from public,anon;
grant execute on function public.bus_cancel_booking(uuid) to authenticated;