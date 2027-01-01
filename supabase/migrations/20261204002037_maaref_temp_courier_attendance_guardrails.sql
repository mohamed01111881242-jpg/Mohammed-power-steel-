
create or replace function public.record_temp_courier_attendance(
 p_booking_id uuid,p_action text,p_latitude double precision default null,p_longitude double precision default null,p_note text default null
) returns jsonb language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare v_booking public.maaref_temp_courier_bookings%rowtype; v_row public.maaref_temp_courier_attendance%rowtype; v_date date:=timezone('Africa/Cairo',now())::date; v_start timestamptz; v_end timestamptz;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_action not in ('check_in','check_out') then raise exception 'حركة حضور غير صالحة'; end if;
 if (p_latitude is null) <> (p_longitude is null) or (p_latitude is not null and (p_latitude not between -90 and 90 or p_longitude not between -180 and 180)) then raise exception 'إحداثيات غير صالحة'; end if;
 select * into v_booking from public.maaref_temp_courier_bookings where id=p_booking_id and selected_courier_user_id=auth.uid() for update;
 if not found then raise exception 'هذا الحجز ليس مسندًا إليك'; end if;
 if v_date < (v_booking.starts_at at time zone 'Africa/Cairo')::date or v_date > (v_booking.ends_at at time zone 'Africa/Cairo')::date then raise exception 'اليوم خارج فترة الحجز'; end if;
 v_start := ((v_date::text||' '||(v_booking.starts_at at time zone 'Africa/Cairo')::time::text)::timestamp at time zone 'Africa/Cairo');
 v_end := v_start + make_interval(mins => round(v_booking.hours_per_day*60)::integer);
 if p_action='check_in' then
   if now() < v_start-interval '60 minutes' or now() > v_end then raise exception 'تسجيل الحضور متاح قبل بداية الوردية بساعة وحتى موعد انتهائها'; end if;
   if exists(select 1 from public.maaref_temp_courier_attendance a where a.booking_id=p_booking_id and a.work_date=v_date and a.checked_in_at is not null) then raise exception 'تم تسجيل حضورك لهذا اليوم بالفعل'; end if;
   insert into public.maaref_temp_courier_attendance(booking_id,work_date,checked_in_at,start_latitude,start_longitude,courier_note)
   values(p_booking_id,v_date,now(),p_latitude,p_longitude,left(coalesce(p_note,''),500)) returning * into v_row;
 else
   select * into v_row from public.maaref_temp_courier_attendance where booking_id=p_booking_id and work_date=v_date for update;
   if not found or v_row.checked_in_at is null then raise exception 'سجّل الحضور أولًا'; end if;
   if v_row.checked_out_at is not null then raise exception 'تم تسجيل الانصراف لهذا اليوم بالفعل'; end if;
   if now() < v_row.checked_in_at + interval '1 hour' then raise exception 'لا يمكن تسجيل الانصراف قبل مرور ساعة على الأقل'; end if;
   update public.maaref_temp_courier_attendance set checked_out_at=now(),end_latitude=p_latitude,end_longitude=p_longitude,courier_note=left(coalesce(p_note,''),500),updated_at=now()
   where id=v_row.id returning * into v_row;
 end if;
 update public.maaref_temp_courier_bookings set status='active',updated_at=now() where id=p_booking_id and status='booked';
 insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details)
 values(p_booking_id,auth.uid(),p_action,jsonb_build_object('attendance_id',v_row.id,'work_date',v_date,'latitude',p_latitude,'longitude',p_longitude));
 return jsonb_build_object('status',p_action,'attendance_id',v_row.id,'work_date',v_date);
end $$;

create or replace function public.list_temp_courier_attendance(p_booking_id uuid)
returns table(attendance_id uuid,work_date date,checked_in_at timestamptz,checked_out_at timestamptz,requester_confirmed boolean,courier_confirmed boolean)
language sql stable security definer set search_path=public,auth,pg_temp as $$
 select a.id,a.work_date,a.checked_in_at,a.checked_out_at,a.requester_confirmed_at is not null,a.courier_confirmed_at is not null
 from public.maaref_temp_courier_attendance a
 join public.maaref_temp_courier_bookings b on b.id=a.booking_id
 where a.booking_id=p_booking_id and auth.uid() is not null and (
  b.requester_user_id=auth.uid() or b.selected_courier_user_id=auth.uid()
  or exists(select 1 from public.memberships m where m.organization_id=b.requester_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager'))
 )
 order by a.work_date
$$;

create or replace function public.open_temp_courier_dispute(p_booking_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare v_booking public.maaref_temp_courier_bookings%rowtype;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if length(trim(coalesce(p_reason,'')))<8 then raise exception 'اكتب سببًا واضحًا لا يقل عن 8 أحرف'; end if;
 select * into v_booking from public.maaref_temp_courier_bookings where id=p_booking_id for update;
 if not found or not (v_booking.requester_user_id=auth.uid() or v_booking.selected_courier_user_id=auth.uid()
   or exists(select 1 from public.memberships m where m.organization_id=v_booking.requester_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager'))) then
  raise exception 'غير مصرح لك بفتح نزاع على هذا الحجز';
 end if;
 if v_booking.status not in ('booked','active','completed') then raise exception 'لا يمكن فتح نزاع على هذه الحالة'; end if;
 update public.maaref_temp_courier_bookings set status='disputed',updated_at=now() where id=p_booking_id;
 insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details) values(p_booking_id,auth.uid(),'dispute_opened',jsonb_build_object('reason',left(trim(p_reason),2000)));
end $$;

revoke all on function public.list_temp_courier_attendance(uuid) from public,anon;
revoke all on function public.open_temp_courier_dispute(uuid,text) from public,anon;
grant execute on function public.list_temp_courier_attendance(uuid) to authenticated;
grant execute on function public.open_temp_courier_dispute(uuid,text) to authenticated;
