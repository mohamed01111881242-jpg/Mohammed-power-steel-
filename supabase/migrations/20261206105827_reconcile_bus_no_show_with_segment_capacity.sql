
create or replace function public.bus_set_booking_status(p_booking_id uuid,p_status text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=(select auth.uid()); v_booking public.bus_bookings; v_trip public.bus_trips; v_promoted integer:=0;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_status not in ('boarded','no_show') then raise exception 'الحالة المطلوبة غير مدعومة'; end if;
 select * into v_booking from public.bus_bookings where id=p_booking_id for update;
 if not found then raise exception 'الحجز غير موجود'; end if;
 select * into v_trip from public.bus_trips where id=v_booking.trip_id for update;
 if v_trip.driver_id<>v_uid and not (select private.is_platform_admin()) then raise exception 'هذا الحجز لا يتبع رحلتك'; end if;
 if v_booking.status<>'confirmed' then raise exception 'الحجز ليس في انتظار الصعود'; end if;
 update public.bus_bookings set status=p_status,boarded_at=case when p_status='boarded' then now() else null end,updated_at=now() where id=p_booking_id;
 if p_status='no_show' and v_trip.status in ('open','full') then
  perform private.bus_refresh_trip_capacity(v_trip.id);
  if v_trip.boarding_closed_at is null then v_promoted:=private.promote_bus_waitlist(v_trip.id); end if;
 end if;
 return jsonb_build_object('ok',true,'promoted_count',v_promoted,
  'message',case when p_status='boarded' then 'تم تأكيد صعود الراكب' else case when v_promoted>0 then 'تم تسجيل عدم الحضور وتأكيد حجز مناسب من قائمة الانتظار' else 'تم تسجيل عدم حضور الراكب' end end);
end; $$;
