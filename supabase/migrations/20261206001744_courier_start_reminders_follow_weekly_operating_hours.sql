-- Align courier start reminders and check-in lateness with the courier's configured weekly operating hours.
create or replace function private.courier_shift_start_time(
 p_user_id uuid,p_source text,p_organization_id uuid,p_work_date date,p_fallback time
)
returns time language plpgsql stable security definer set search_path=''
as $$
declare v_open time;v_off boolean;
begin
 if p_source='company' then
  select h.opens_at,h.is_off into v_open,v_off from public.courier_operating_hours h
  where h.courier_user_id=p_user_id and h.organization_id=p_organization_id
   and h.weekday=extract(dow from p_work_date)::smallint limit 1;
  if found then return case when v_off then null else v_open end; end if;
 elsif p_source='platform' then
  select h.opens_at,h.is_off into v_open,v_off from public.platform_courier_operating_hours h
  where h.user_id=p_user_id and h.weekday=extract(dow from p_work_date)::smallint limit 1;
  if found then return case when v_off then null else v_open end; end if;
 end if;
 return p_fallback;
end;
$$;

create or replace function public.get_my_courier_start_assignment()
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_assignment public.courier_start_assignments%rowtype;v_today date := (now() at time zone 'Africa/Cairo')::date;v_attendance jsonb;v_shift_start time;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 select * into v_assignment from public.courier_start_assignments
 where user_id=auth.uid() and is_active and v_today between active_from and active_until order by updated_at desc limit 1;
 if v_assignment.id is null then return jsonb_build_object('assigned',false); end if;
 v_shift_start:=private.courier_shift_start_time(v_assignment.user_id,v_assignment.courier_source,v_assignment.organization_id,v_today,v_assignment.start_time);
 select jsonb_build_object('checked_in',true,'checked_in_at',a.checked_in_at,'distance_m',a.distance_m,'status',a.status)
 into v_attendance from public.courier_start_attendance a where a.assignment_id=v_assignment.id and a.work_date=v_today;
 return jsonb_build_object('assigned',true,'assignment',jsonb_build_object(
  'id',v_assignment.id,'source',v_assignment.courier_source,'organization_id',v_assignment.organization_id,
  'place_label',v_assignment.place_label,'latitude',v_assignment.latitude,'longitude',v_assignment.longitude,
  'radius_m',v_assignment.radius_m,'start_time',v_shift_start,'active_from',v_assignment.active_from,'active_until',v_assignment.active_until
 ),'attendance',coalesce(v_attendance,'{"checked_in":false}'::jsonb));
end;
$$;

create or replace function public.check_courier_start_location(p_latitude double precision,p_longitude double precision,p_accuracy_m double precision default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_assignment public.courier_start_assignments%rowtype;v_today date := (now() at time zone 'Africa/Cairo')::date;
 v_distance double precision;v_new_id uuid;v_shift_start time;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then raise exception 'إحداثيات الموقع غير صحيحة'; end if;
 if p_accuracy_m is not null and p_accuracy_m>100 then raise exception 'دقة تحديد الموقع ضعيفة. حاول مرة أخرى من مكان مفتوح'; end if;
 select * into v_assignment from public.courier_start_assignments where user_id=auth.uid() and is_active and v_today between active_from and active_until for update;
 if v_assignment.id is null then raise exception 'لا يوجد تكليف نقطة بداية عمل ساري لهذا الأسبوع'; end if;
 v_shift_start:=private.courier_shift_start_time(v_assignment.user_id,v_assignment.courier_source,v_assignment.organization_id,v_today,v_assignment.start_time);
 if v_shift_start is null then raise exception 'اليوم إجازة حسب جدول الوردية المعتمد'; end if;
 v_distance:=6371000*acos(least(1,greatest(-1,sin(radians(v_assignment.latitude))*sin(radians(p_latitude))+
  cos(radians(v_assignment.latitude))*cos(radians(p_latitude))*cos(radians(p_longitude-v_assignment.longitude)))));
 if v_distance>v_assignment.radius_m then
  return jsonb_build_object('ok',false,'reason','outside_geofence','distance_m',round(v_distance::numeric),'radius_m',v_assignment.radius_m,
   'message','أنت خارج نطاق نقطة البداية المحددة. اقترب من الموقع ثم أعد المحاولة.');
 end if;
 insert into public.courier_start_attendance(assignment_id,user_id,work_date,latitude,longitude,accuracy_m,distance_m,status)
 values(v_assignment.id,auth.uid(),v_today,p_latitude,p_longitude,p_accuracy_m,v_distance,
  case when (now() at time zone 'Africa/Cairo')::time>v_shift_start then 'late' else 'present' end)
 on conflict(assignment_id,work_date) do nothing returning id into v_new_id;
 if v_new_id is null then return jsonb_build_object('ok',true,'already_checked_in',true,'message','تم تسجيل حضورك اليوم بالفعل.'); end if;
 return jsonb_build_object('ok',true,'already_checked_in',false,'distance_m',round(v_distance::numeric),'message','تم تسجيل حضورك من نقطة البداية بنجاح.');
end;
$$;

create or replace function public.admin_list_courier_start_assignments()
returns table(assignment_id uuid,user_id uuid,courier_email text,courier_name text,courier_source text,organization_name text,
 place_label text,latitude double precision,longitude double precision,radius_m integer,start_time time,active_from date,active_until date,
 is_active boolean,today_checked_in boolean,last_checkin_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
declare v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 return query
 select a.id,a.user_id,u.email::text,coalesce(nullif(cp.display_name,''),nullif(pp.display_name,''),nullif(pr.full_name,''),u.email::text),
  a.courier_source,o.name,a.place_label,a.latitude,a.longitude,a.radius_m,
  private.courier_shift_start_time(a.user_id,a.courier_source,a.organization_id,v_today,a.start_time),
  a.active_from,a.active_until,a.is_active,
  exists(select 1 from public.courier_start_attendance atn where atn.assignment_id=a.id and atn.work_date=v_today),
  (select atn.checked_in_at from public.courier_start_attendance atn where atn.assignment_id=a.id and atn.work_date=v_today limit 1)
 from public.courier_start_assignments a join auth.users u on u.id=a.user_id
 left join public.organizations o on o.id=a.organization_id
 left join public.delivery_courier_profiles cp on cp.organization_id=a.organization_id and cp.courier_user_id=a.user_id
 left join public.platform_courier_profiles pp on pp.user_id=a.user_id
 left join public.profiles pr on pr.id=a.user_id order by a.is_active desc,a.active_until,a.start_time;
end;
$$;

create or replace function public.process_courier_start_reminders()
returns integer language plpgsql security definer set search_path=''
as $$
declare r record;v_count integer:=0;v_local timestamp without time zone;
begin
 v_local:=now() at time zone 'Africa/Cairo';
 for r in select a.id,a.user_id,a.place_label,a.radius_m,
  private.courier_shift_start_time(a.user_id,a.courier_source,a.organization_id,v_local::date,a.start_time) as shift_start_time
  from public.courier_start_assignments a
  where a.is_active and v_local::date between a.active_from and a.active_until
 loop
  if r.shift_start_time is not null and v_local::time >= (r.shift_start_time-interval '10 minutes')
   and v_local::time < r.shift_start_time
   and not exists(select 1 from public.courier_start_reminder_log l where l.assignment_id=r.id and l.work_date=v_local::date)
  then
   insert into public.courier_start_reminder_log(assignment_id,user_id,work_date) values(r.id,r.user_id,v_local::date) on conflict do nothing;
   if found then
    perform private.queue_maaref_notification(r.user_id,'courier_start_reminder:'||r.id::text||':'||v_local::date::text,'courier_shift',
     'تنبيه: باقي 10 دقائق على بداية الوردية','يجب التواجد الآن في نقطة البداية: '||r.place_label||'. سيتم تسجيل الحضور من نفس الموقع المحدد.',
     'courier.html',jsonb_build_object('assignment_id',r.id,'radius_m',r.radius_m,'start_time',r.shift_start_time));
    v_count:=v_count+1;
   end if;
  end if;
 end loop;
 return v_count;
end;
$$;
