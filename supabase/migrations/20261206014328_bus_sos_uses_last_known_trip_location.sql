create or replace function public.bus_create_trip_case(p_trip_id uuid,p_booking_id uuid,p_case_type text,p_category text,p_details text,p_lat double precision default null,p_lng double precision default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=(select auth.uid()); v_trip public.bus_trips; v_case uuid; v_admin record; v_other uuid; v_lat double precision; v_lng double precision;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_case_type not in ('complaint','sos') then raise exception 'نوع البلاغ غير صحيح'; end if;
 if length(trim(coalesce(p_details,'')))<4 then raise exception 'اكتب تفاصيل مختصرة تساعدنا على التدخل'; end if;
 if (p_lat is not null and abs(p_lat)>90) or (p_lng is not null and abs(p_lng)>180) then raise exception 'إحداثيات الموقع غير صحيحة'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id;
 if not found then raise exception 'الرحلة غير موجودة'; end if;
 if v_trip.driver_id<>v_uid and not exists(select 1 from public.bus_bookings where id=p_booking_id and trip_id=p_trip_id and customer_id=v_uid and status in ('confirmed','boarded','no_show','cancelled')) then raise exception 'لا تملك صلاحية الإبلاغ عن هذه الرحلة'; end if;
 if v_trip.driver_id=v_uid and p_booking_id is not null and not exists(select 1 from public.bus_bookings where id=p_booking_id and trip_id=p_trip_id) then raise exception 'الحجز غير مرتبط بالرحلة'; end if;
 v_lat:=coalesce(p_lat,v_trip.current_lat);v_lng:=coalesce(p_lng,v_trip.current_lng);
 insert into public.bus_trip_cases(trip_id,booking_id,reporter_id,driver_id,case_type,category,details,current_lat,current_lng)
 values(p_trip_id,p_booking_id,v_uid,v_trip.driver_id,p_case_type,coalesce(nullif(trim(p_category),''),'other'),trim(p_details),v_lat,v_lng) returning id into v_case;
 for v_admin in select user_id from public.platform_admins loop
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(v_admin.user_id,'bus_case_'||v_case::text,'system',case when p_case_type='sos' then '🚨 استغاثة عاجلة من رحلة باص' else 'شكوى جديدة في رحلة باص' end,left(trim(p_details),220),'./bus-admin.html#cases',jsonb_build_object('case_id',v_case,'trip_id',p_trip_id,'type',p_case_type,'lat',v_lat,'lng',v_lng));
 end loop;
 if v_uid<>v_trip.driver_id then v_other:=v_trip.driver_id; else select customer_id into v_other from public.bus_bookings where id=p_booking_id; end if;
 if v_other is not null and v_other<>v_uid then
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(v_other,'bus_case_participant_'||v_case::text,'system',case when p_case_type='sos' then 'استغاثة عاجلة في الرحلة' else 'بلاغ بخصوص الرحلة' end,left(trim(p_details),180),'./bus.html',jsonb_build_object('case_id',v_case,'trip_id',p_trip_id,'type',p_case_type));
 end if;
 return v_case;
end; $$;