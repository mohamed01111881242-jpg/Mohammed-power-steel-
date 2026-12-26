
create table if not exists public.maaref_temp_courier_attendance (
 id uuid primary key default gen_random_uuid(),
 booking_id uuid not null references public.maaref_temp_courier_bookings(id) on delete cascade,
 work_date date not null,
 checked_in_at timestamptz,
 checked_out_at timestamptz,
 start_latitude double precision,
 start_longitude double precision,
 end_latitude double precision,
 end_longitude double precision,
 courier_note text not null default '',
 requester_confirmed_at timestamptz,
 courier_confirmed_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(booking_id,work_date),
 check ((start_latitude is null and start_longitude is null) or (start_latitude between -90 and 90 and start_longitude between -180 and 180)),
 check ((end_latitude is null and end_longitude is null) or (end_latitude between -90 and 90 and end_longitude between -180 and 180))
);
create index if not exists maaref_temp_attendance_booking_date_idx on public.maaref_temp_courier_attendance(booking_id,work_date);
alter table public.maaref_temp_courier_attendance enable row level security;
drop policy if exists maaref_temp_attendance_participant_read on public.maaref_temp_courier_attendance;
create policy maaref_temp_attendance_participant_read on public.maaref_temp_courier_attendance for select to authenticated using (
 exists(select 1 from public.maaref_temp_courier_bookings b where b.id=booking_id and (
  b.requester_user_id=auth.uid() or b.selected_courier_user_id=auth.uid()
  or exists(select 1 from public.memberships m where m.organization_id=b.requester_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager'))
 ))
);
revoke all on public.maaref_temp_courier_attendance from anon,authenticated;
grant select on public.maaref_temp_courier_attendance to authenticated;

create or replace function public.record_temp_courier_attendance(
 p_booking_id uuid,p_action text,p_latitude double precision default null,p_longitude double precision default null,p_note text default null
) returns jsonb language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare v_booking public.maaref_temp_courier_bookings%rowtype; v_row public.maaref_temp_courier_attendance%rowtype; v_date date:=timezone('Africa/Cairo',now())::date; v_start timestamptz; v_end timestamptz;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_action not in ('check_in','check_out') then raise exception 'حركة حضور غير صالحة'; end if;
 select * into v_booking from public.maaref_temp_courier_bookings where id=p_booking_id and selected_courier_user_id=auth.uid() for update;
 if not found then raise exception 'هذا الحجز ليس مسندًا إليك'; end if;
 if v_date < (v_booking.starts_at at time zone 'Africa/Cairo')::date or v_date > (v_booking.ends_at at time zone 'Africa/Cairo')::date then raise exception 'اليوم خارج فترة الحجز'; end if;
 if p_latitude is not null and (p_latitude not between -90 and 90 or p_longitude is null or p_longitude not between -180 and 180) then raise exception 'إحداثيات غير صالحة'; end if;
 v_start := ((v_date::text||' '||(v_booking.starts_at at time zone 'Africa/Cairo')::time::text)::timestamp at time zone 'Africa/Cairo');
 v_end := v_start + make_interval(mins => round(v_booking.hours_per_day*60)::integer);
 if p_action='check_in' then
   if now() < v_start-interval '60 minutes' or now() > v_end then raise exception 'تسجيل الحضور متاح قبل بداية الوردية بساعة وحتى موعد انتهائها'; end if;
   insert into public.maaref_temp_courier_attendance(booking_id,work_date,checked_in_at,start_latitude,start_longitude,courier_note)
   values(p_booking_id,v_date,now(),p_latitude,p_longitude,left(coalesce(p_note,''),500))
   on conflict(booking_id,work_date) do update set checked_in_at=case when maaref_temp_courier_attendance.checked_in_at is null then now() else maaref_temp_courier_attendance.checked_in_at end,
      start_latitude=coalesce(excluded.start_latitude,maaref_temp_courier_attendance.start_latitude),
      start_longitude=coalesce(excluded.start_longitude,maaref_temp_courier_attendance.start_longitude),
      courier_note=excluded.courier_note,updated_at=now()
   returning * into v_row;
   if v_row.checked_in_at is distinct from now() and v_row.checked_in_at is not null then raise exception 'تم تسجيل حضورك لهذا اليوم بالفعل'; end if;
 else
   select * into v_row from public.maaref_temp_courier_attendance where booking_id=p_booking_id and work_date=v_date for update;
   if not found or v_row.checked_in_at is null then raise exception 'سجّل الحضور أولًا'; end if;
   if v_row.checked_out_at is not null then raise exception 'تم تسجيل الانصراف لهذا اليوم بالفعل'; end if;
   if now() < v_row.checked_in_at + make_interval(mins=>round(least(v_booking.hours_per_day,1)*60)::integer) then raise exception 'لا يمكن تسجيل الانصراف قبل مرور ساعة على الأقل'; end if;
   update public.maaref_temp_courier_attendance set checked_out_at=now(),end_latitude=p_latitude,end_longitude=p_longitude,courier_note=left(coalesce(p_note,''),500),updated_at=now()
   where id=v_row.id returning * into v_row;
 end if;
 update public.maaref_temp_courier_bookings set status='active',updated_at=now() where id=p_booking_id and status='booked';
 insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details)
 values(p_booking_id,auth.uid(),p_action,jsonb_build_object('attendance_id',v_row.id,'work_date',v_date,'latitude',p_latitude,'longitude',p_longitude));
 return jsonb_build_object('status',p_action,'attendance_id',v_row.id,'work_date',v_date);
end $$;

create or replace function public.confirm_temp_courier_attendance(p_attendance_id uuid,p_note text default null)
returns jsonb language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare v_row public.maaref_temp_courier_attendance%rowtype; v_booking public.maaref_temp_courier_bookings%rowtype; v_count integer; v_confirmed integer;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 select * into v_row from public.maaref_temp_courier_attendance where id=p_attendance_id for update;
 if not found or v_row.checked_out_at is null then raise exception 'سجل الوردية غير جاهز للتأكيد'; end if;
 select * into v_booking from public.maaref_temp_courier_bookings where id=v_row.booking_id for update;
 if auth.uid()=v_booking.selected_courier_user_id then
  update public.maaref_temp_courier_attendance set courier_confirmed_at=coalesce(courier_confirmed_at,now()),updated_at=now() where id=p_attendance_id;
 elsif auth.uid()=v_booking.requester_user_id or exists(select 1 from public.memberships m where m.organization_id=v_booking.requester_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager')) then
  update public.maaref_temp_courier_attendance set requester_confirmed_at=coalesce(requester_confirmed_at,now()),updated_at=now() where id=p_attendance_id;
 else raise exception 'غير مصرح لك بتأكيد سجل الوردية'; end if;
 select count(*) into v_count from public.maaref_temp_courier_attendance where booking_id=v_booking.id and checked_out_at is not null;
 select count(*) into v_confirmed from public.maaref_temp_courier_attendance where booking_id=v_booking.id and checked_out_at is not null and requester_confirmed_at is not null and courier_confirmed_at is not null;
 if v_count>=v_booking.work_days and v_confirmed=v_count then
  update public.maaref_temp_courier_bookings set status='completed',requester_confirmed_at=now(),courier_confirmed_at=now(),updated_at=now() where id=v_booking.id;
 end if;
 insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details) values(v_booking.id,auth.uid(),'attendance_confirmed',jsonb_build_object('attendance_id',p_attendance_id,'note',left(coalesce(p_note,''),500)));
 return jsonb_build_object('requester_confirmed',exists(select 1 from public.maaref_temp_courier_attendance where id=p_attendance_id and requester_confirmed_at is not null),'courier_confirmed',exists(select 1 from public.maaref_temp_courier_attendance where id=p_attendance_id and courier_confirmed_at is not null),'booking_status',(select status from public.maaref_temp_courier_bookings where id=v_booking.id));
end $$;

create or replace function public.list_my_temp_courier_bookings()
returns table(
 booking_id uuid,title text,city text,area text,starts_at timestamptz,ends_at timestamptz,
 status text,requester_kind text,selected_courier_user_id uuid,selected_courier_source text,
 accepted_amount_egp numeric,work_days integer,hours_per_day numeric,work_description text,
 requester_contact_name text,requester_contact_phone text,work_address text,checked_in_at timestamptz,checked_out_at timestamptz
) language sql stable security definer set search_path=public,auth,pg_temp as $$
 select b.id,b.title,b.city,b.area,b.starts_at,b.ends_at,b.status,b.requester_kind,b.selected_courier_user_id,b.selected_courier_source,b.accepted_amount_egp,b.work_days,b.hours_per_day,b.work_description,
  b.requester_contact_name,b.requester_contact_phone,b.work_address,
  (select max(a.checked_in_at) from public.maaref_temp_courier_attendance a where a.booking_id=b.id),
  (select max(a.checked_out_at) from public.maaref_temp_courier_attendance a where a.booking_id=b.id)
 from public.maaref_temp_courier_bookings b
 where auth.uid() is not null and (b.requester_user_id=auth.uid() or b.selected_courier_user_id=auth.uid()
  or exists(select 1 from public.memberships m where m.organization_id=b.requester_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager')))
 order by b.created_at desc
$$;

revoke all on function public.record_temp_courier_attendance(uuid,text,double precision,double precision,text) from public,anon;
revoke all on function public.confirm_temp_courier_attendance(uuid,text) from public,anon;
grant execute on function public.record_temp_courier_attendance(uuid,text,double precision,double precision,text) to authenticated;
grant execute on function public.confirm_temp_courier_attendance(uuid,text) to authenticated;
