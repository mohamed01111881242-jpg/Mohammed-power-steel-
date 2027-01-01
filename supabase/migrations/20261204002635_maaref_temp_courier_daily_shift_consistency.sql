
create or replace function public.create_temp_courier_booking(
 p_organization_id uuid,p_title text,p_work_description text,p_city text,p_area text,p_work_address text,
 p_starts_at timestamptz,p_ends_at timestamptz,p_work_days integer,p_hours_per_day numeric,
 p_pay_model text,p_offered_amount_egp numeric,p_expected_tasks text,p_equipment_notes text,
 p_contact_name text,p_contact_phone text
) returns uuid
language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare v_id uuid; v_kind text; v_date_count integer;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
 if coalesce(trim(p_title),'')='' or coalesce(trim(p_work_description),'')='' or coalesce(trim(p_city),'')='' or coalesce(trim(p_area),'')='' then raise exception 'أكمل عنوان العمل والوصف والمنطقة'; end if;
 if coalesce(trim(p_contact_name),'')='' or coalesce(trim(p_contact_phone),'')='' then raise exception 'أدخل اسم ورقم مسؤول التواصل'; end if;
 if p_starts_at<now() or p_starts_at>now()+interval '90 days' or p_ends_at<=p_starts_at then raise exception 'موعد العمل غير صالح'; end if;
 if p_work_days not between 1 and 30 or p_hours_per_day not between 1 and 16 then raise exception 'مدة العمل أو عدد الساعات غير صالح'; end if;
 v_date_count:=((p_ends_at at time zone 'Africa/Cairo')::date-(p_starts_at at time zone 'Africa/Cairo')::date)+1;
 if v_date_count<>p_work_days then raise exception 'عدد أيام العمل يجب أن يطابق عدد التواريخ بين البداية والنهاية'; end if;
 if p_pay_model not in ('fixed_day','fixed_total','negotiable') or coalesce(p_offered_amount_egp,0)<0 then raise exception 'طريقة الأجر غير صالحة'; end if;
 if p_organization_id is null then v_kind:='individual';
 else
  if not exists(select 1 from public.memberships m where m.organization_id=p_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager')) then raise exception 'لا تملك صلاحية الحجز لهذا النشاط'; end if;
  v_kind:='organization';
 end if;
 insert into public.maaref_temp_courier_bookings(requester_user_id,requester_organization_id,requester_kind,title,work_description,city,area,work_address,starts_at,ends_at,work_days,hours_per_day,pay_model,offered_amount_egp,expected_tasks,equipment_notes,requester_contact_name,requester_contact_phone)
 values(auth.uid(),p_organization_id,v_kind,trim(p_title),trim(p_work_description),trim(p_city),trim(p_area),nullif(trim(p_work_address),''),p_starts_at,p_ends_at,p_work_days,p_hours_per_day,p_pay_model,p_offered_amount_egp,nullif(trim(p_expected_tasks),''),nullif(trim(p_equipment_notes),''),trim(p_contact_name),trim(p_contact_phone))
 returning id into v_id;
 insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details) values(v_id,auth.uid(),'booking_created',jsonb_build_object('requester_kind',v_kind,'days',p_work_days,'hours_per_day',p_hours_per_day));
 return v_id;
end $$;

create or replace function public.record_temp_courier_attendance(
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
 insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details) values(p_booking_id,auth.uid(),p_action,jsonb_build_object('attendance_id',a.id,'work_date',v_date,'latitude',p_latitude,'longitude',p_longitude,'note',left(coalesce(p_note,''),300)));
 return jsonb_build_object('status',case when p_action='check_in' then 'active' else (select status from public.maaref_temp_courier_bookings where id=p_booking_id) end,'attendance_id',a.id,'work_date',v_date,'completed_days',case when p_action='check_out' then v_done else null end);
end $$;

drop function if exists public.list_my_temp_courier_bookings();
create function public.list_my_temp_courier_bookings()
returns table(
 booking_id uuid,title text,city text,area text,starts_at timestamptz,ends_at timestamptz,status text,requester_kind text,
 selected_courier_user_id uuid,selected_courier_source text,accepted_amount_egp numeric,work_days integer,hours_per_day numeric,
 work_description text,requester_contact_name text,requester_contact_phone text,work_address text,checked_in_at timestamptz,
 checked_out_at timestamptz,requester_confirmed_at timestamptz,courier_confirmed_at timestamptz
) language sql stable security definer set search_path=public,auth,pg_temp as $$
 select b.id,b.title,b.city,b.area,b.starts_at,b.ends_at,b.status,b.requester_kind,b.selected_courier_user_id,b.selected_courier_source,b.accepted_amount_egp,b.work_days,b.hours_per_day,b.work_description,b.requester_contact_name,b.requester_contact_phone,b.work_address,
  coalesce((select min(a.checked_in_at) from public.maaref_temp_courier_attendance a where a.booking_id=b.id),b.checked_in_at),
  coalesce((select max(a.checked_out_at) from public.maaref_temp_courier_attendance a where a.booking_id=b.id),b.checked_out_at),
  b.requester_confirmed_at,b.courier_confirmed_at
 from public.maaref_temp_courier_bookings b
 where auth.uid() is not null and (b.requester_user_id=auth.uid() or b.selected_courier_user_id=auth.uid()
  or exists(select 1 from public.memberships m where m.organization_id=b.requester_organization_id and m.user_id=auth.uid() and m.member_role in ('owner','admin','manager')))
 order by b.created_at desc
$$;

revoke all on function public.create_temp_courier_booking(uuid,text,text,text,text,text,timestamptz,timestamptz,integer,numeric,text,numeric,text,text,text,text) from public,anon;
revoke all on function public.record_temp_courier_attendance(uuid,text,double precision,double precision,text) from public,anon;
revoke all on function public.list_my_temp_courier_bookings() from public,anon;
grant execute on function public.create_temp_courier_booking(uuid,text,text,text,text,text,timestamptz,timestamptz,integer,numeric,text,numeric,text,text,text,text) to authenticated;
grant execute on function public.record_temp_courier_attendance(uuid,text,double precision,double precision,text) to authenticated;
grant execute on function public.list_my_temp_courier_bookings() to authenticated;
