revoke all on function private.promote_bus_waitlist(uuid) from public, anon, authenticated;
create or replace function public.bus_close_boarding(p_trip_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_uid uuid := (select auth.uid()); v_trip public.bus_trips;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found then raise exception 'الرحلة غير موجودة'; end if;
 if v_trip.driver_id<>v_uid and not (select private.is_platform_admin()) then raise exception 'غير مصرح بإغلاق الصعود لهذه الرحلة'; end if;
 if v_trip.status not in ('open','full') then raise exception 'الرحلة ليست نشطة'; end if;
 if v_trip.boarding_closed_at is not null then return jsonb_build_object('ok',true,'message','الصعود مغلق بالفعل'); end if;
 if exists(select 1 from public.bus_bookings where trip_id=p_trip_id and status='confirmed') then
  raise exception 'قبل التحرك: أكد صعود كل راكب أو سجّل عدم حضوره من قائمة الحجوزات';
 end if;
 update public.bus_trips set boarding_closed_at=now(),updated_at=now() where id=p_trip_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 select b.customer_id,'bus_boarding_closed_'||b.id::text,'delivery','الباص بدأ التحرك',
  'تم إغلاق الصعود وبدأت الرحلة. تابع موقع الباص من صفحة الحجز.','./bus.html',
  jsonb_build_object('trip_id',p_trip_id,'booking_id',b.id)
 from public.bus_bookings b where b.trip_id=p_trip_id and b.status in ('confirmed','boarded')
 on conflict do nothing;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 select w.customer_id,'bus_waitlist_closed_'||w.id::text,'delivery','تم إغلاق الصعود لهذه الرحلة',
  'السائق بدأ التحرك، ولن يتم تحويل قائمة الانتظار إلى حجز في هذه الرحلة.','./bus.html',
  jsonb_build_object('trip_id',p_trip_id,'waitlist_id',w.id)
 from public.bus_waitlist w where w.trip_id=p_trip_id and w.status='waiting'
 on conflict do nothing;
 return jsonb_build_object('ok',true,'message','تم إغلاق الصعود وإبلاغ الركاب وقائمة الانتظار');
end;
$$;
grant execute on function public.bus_close_boarding(uuid) to authenticated;