
drop function if exists public.record_temp_courier_attendance(uuid,text,double precision,double precision,text);
create function public.record_temp_courier_attendance(
 p_booking_id uuid,p_action text,p_latitude double precision default null,p_longitude double precision default null,p_note text default null
) returns jsonb language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare
 b public.maaref_temp_courier_bookings%rowtype;
 a public.maaref_temp_courier_attendance%rowtype;
 v_date date:=timezone('Africa/Cairo',now())::date;
 v_start timestamptz; v_end timestamptz; v_done integer;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_action not in ('check_in','check_out') then raise exception 'حركة حضور غير صالحة'; end if;
 if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then raise exception 'يجب تفعيل الموقع بإحداثيات صحيحة لتسجيل الحضور والانصراف'; end if;
 select * into b from public.maaref_temp_courier_bookings where id=p_booking_id and selected_courier_user_id=auth.uid() for update;
 if not found then raise exception 'هذا الحجز ليس مسندًا إليك'; end if;
 if v_date<(b.starts_at at time zone 'Africa/Cairo')::date or v_date>(b.ends_at at time zone 'Africa/Cairo')::date then raise exception 'اليوم خارج فترة الحجز'; end if;
 v_start:=((v_date::text||' '||(b.starts_at at time zone 'Africa/Cairo')::time::text)::timestamp at time zone 'Africa/Cairo');
 v_end:=v_start+make_interval(mins=>round(b.hours_per_day*60)::integer);
 if p_action='check_in' then
  if b.status not in ('booked','active') or now()<v_start-interval '60 minutes' or now()>v_end then raise exception 'تسجيل الحضور متاح قبل بداية الوردية بساعة وحتى موعد انتهائها'; end if;
  if exists(select 1 from public.maaref_temp_courier_attendance x where x.booking_id=p_booking_id and x.work_date=v_date and x.checked_in_at is not null) then raise exception 'تم تسجيل حضورك لهذا اليوم بالفعل'; end if;
  insert into public.maaref_temp_courier_attendance(booking_id,work_date,checked_in_at,start_latitude,start_longitude,courier_note)
  values(p_booking_id,v_date,now(),p_latitude,p_longitude,left(coalesce(p_note,''),500)) returning * into a;
  update public.maaref_temp_courier_bookings set checked_in_at=coalesce(checked_in_at,a.checked_in_at),actual_start_latitude=coalesce(actual_start_latitude,p_latitude),actual_start_longitude=coalesce(actual_start_longitude,p_longitude),status='active',updated_at=now() where id=p_booking_id;
 else
  select * into a from public.maaref_temp_courier_attendance where booking_id=p_booking_id and work_date=v_date for update;
  if not found or a.checked_in_at is null then raise exception 'سجّل الحضور أولًا'; end if;
  if a.checked_out_at is not null then raise exception 'تم تسجيل الانصراف لهذا اليوم بالفعل'; end if;
  if now()<a.checked_in_at+interval '1 hour' then raise exception 'لا يمكن تسجيل الانصراف قبل مرور ساعة على الأقل'; end if;
  update public.maaref_temp_courier_attendance set checked_out_at=now(),end_latitude=p_latitude,end_longitude=p_longitude,courier_note=left(coalesce(p_note,''),500),updated_at=now() where id=a.id returning * into a;
  select count(*) into v_done from public.maaref_temp_courier_attendance x where x.booking_id=p_booking_id and x.checked_out_at is not null;
  if v_done>=b.work_days then
   update public.maaref_temp_courier_bookings set checked_out_at=now(),actual_end_latitude=p_latitude,actual_end_longitude=p_longitude,status='completed',updated_at=now() where id=p_booking_id;
  else
   update public.maaref_temp_courier_bookings set status='active',updated_at=now() where id=p_booking_id;
  end if;
 end if;
 insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details)
 values(p_booking_id,auth.uid(),p_action,jsonb_build_object('attendance_id',a.id,'work_date',v_date,'latitude',p_latitude,'longitude',p_longitude,'note',left(coalesce(p_note,''),300)));
 perform private.queue_maaref_notification(b.requester_user_id,'temp_attendance:'||p_booking_id::text||':'||v_date::text||':'||p_action,'courier_booking',
  case when p_action='check_in' then 'المندوب سجل حضور اليوم' else 'المندوب سجل انصراف اليوم' end,
  case when p_action='check_in' then 'بدأ المندوب وردية اليوم وتم توثيق موقع الحضور.' else 'سجل المندوب انصراف وردية اليوم. راجع سجل العمل عند الحاجة.' end,
  case when b.requester_kind='organization' then '/provider.html#temp-bookings' else '/customer.html#temp-bookings' end,jsonb_build_object('booking_id',p_booking_id,'work_date',v_date));
 return jsonb_build_object('status',case when p_action='check_in' then 'active' else (select status from public.maaref_temp_courier_bookings where id=p_booking_id) end,'attendance_id',a.id,'work_date',v_date,'completed_days',case when p_action='check_out' then v_done else null end);
end $$;
revoke all on function public.record_temp_courier_attendance(uuid,text,double precision,double precision,text) from public,anon;
grant execute on function public.record_temp_courier_attendance(uuid,text,double precision,double precision,text) to authenticated;
