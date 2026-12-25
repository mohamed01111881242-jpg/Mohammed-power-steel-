create or replace function public.check_courier_start_location(
 p_latitude double precision,p_longitude double precision,p_accuracy_m double precision default null
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare
 v_assignment public.courier_start_assignments%rowtype;
 v_today date := (now() at time zone 'Africa/Cairo')::date;
 v_distance double precision;v_new_id uuid;v_shift_start time;v_has_group boolean:=false;v_zone_name text;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then raise exception 'إحداثيات الموقع غير صحيحة'; end if;
 if p_accuracy_m is not null and p_accuracy_m>100 then raise exception 'دقة تحديد الموقع ضعيفة. حاول مرة أخرى من مكان مفتوح'; end if;
 select * into v_assignment from public.courier_start_assignments
 where user_id=auth.uid() and is_active and v_today between active_from and active_until for update;
 if v_assignment.id is null then raise exception 'لا يوجد تكليف نقطة بداية عمل ساري لهذا الأسبوع'; end if;
 v_shift_start:=private.courier_shift_start_time(v_assignment.user_id,v_assignment.courier_source,v_assignment.organization_id,v_today,v_assignment.start_time);
 if v_shift_start is null then raise exception 'اليوم إجازة حسب جدول الوردية المعتمد'; end if;
 select exists(
  select 1 from public.courier_zone_group_members m
  join public.courier_zone_groups g on g.id=m.group_id and g.is_active
  where m.user_id=auth.uid() and g.courier_source=v_assignment.courier_source
   and (g.organization_id is not distinct from v_assignment.organization_id)
 ) into v_has_group;
 if v_has_group then
  select z.name into v_zone_name
  from public.courier_zone_group_members m
  join public.courier_zone_groups g on g.id=m.group_id and g.is_active
  join public.courier_operating_zones z on z.group_id=g.id and z.is_active
  where m.user_id=auth.uid() and g.courier_source=v_assignment.courier_source
   and g.organization_id is not distinct from v_assignment.organization_id
   and private.point_in_courier_polygon(p_latitude,p_longitude,z.polygon_coordinates)
  order by z.created_at limit 1;
  if v_zone_name is null then
   if not exists(
    select 1 from public.courier_zone_group_members m join public.courier_zone_groups g on g.id=m.group_id and g.is_active
    join public.courier_operating_zones z on z.group_id=g.id and z.is_active
    where m.user_id=auth.uid() and g.courier_source=v_assignment.courier_source and g.organization_id is not distinct from v_assignment.organization_id
   ) then raise exception 'مجموعة تشغيلك لم يتم رسم نطاق لها بعد. تواصل مع الإدارة'; end if;
   return jsonb_build_object('ok',false,'reason','outside_operating_zones','message','أنت خارج جميع مناطق التشغيل المسموح بها لمجموعتك. انتقل إلى إحدى المناطق المحددة على الخريطة.');
  end if;
  v_distance:=0;
 else
  v_distance:=6371000*acos(least(1,greatest(-1,
   sin(radians(v_assignment.latitude))*sin(radians(p_latitude))+
   cos(radians(v_assignment.latitude))*cos(radians(p_latitude))*cos(radians(p_longitude-v_assignment.longitude))
  )));
  if v_distance>v_assignment.radius_m then
   return jsonb_build_object('ok',false,'reason','outside_geofence','distance_m',round(v_distance::numeric),'radius_m',v_assignment.radius_m,
    'message','أنت خارج نطاق نقطة البداية المحددة. اقترب من الموقع ثم أعد المحاولة.');
  end if;
 end if;
 insert into public.courier_start_attendance(assignment_id,user_id,work_date,latitude,longitude,accuracy_m,distance_m,status)
 values(v_assignment.id,auth.uid(),v_today,p_latitude,p_longitude,p_accuracy_m,v_distance,
  case when (now() at time zone 'Africa/Cairo')::time>v_shift_start then 'late' else 'present' end)
 on conflict(assignment_id,work_date) do nothing returning id into v_new_id;
 if v_new_id is null then return jsonb_build_object('ok',true,'already_checked_in',true,'message','تم تسجيل حضورك اليوم بالفعل.'); end if;
 return jsonb_build_object('ok',true,'already_checked_in',false,'distance_m',round(v_distance::numeric),'zone_name',v_zone_name,'message',case when v_zone_name is not null then 'تم تسجيل حضورك داخل نطاق التشغيل: '||v_zone_name else 'تم تسجيل حضورك من نقطة البداية بنجاح.' end);
end;
$$;
revoke all on function public.check_courier_start_location(double precision,double precision,double precision) from public,anon;
grant execute on function public.check_courier_start_location(double precision,double precision,double precision) to authenticated;
notify pgrst,'reload schema';