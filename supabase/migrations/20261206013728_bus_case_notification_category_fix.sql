create or replace function public.bus_create_trip_case(p_trip_id uuid,p_booking_id uuid,p_case_type text,p_category text,p_details text,p_lat double precision default null,p_lng double precision default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=(select auth.uid()); v_trip public.bus_trips; v_case uuid; v_admin record; v_other uuid;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_case_type not in ('complaint','sos') then raise exception 'نوع البلاغ غير صحيح'; end if;
 if length(trim(coalesce(p_details,'')))<4 then raise exception 'اكتب تفاصيل مختصرة تساعدنا على التدخل'; end if;
 if (p_lat is not null and abs(p_lat)>90) or (p_lng is not null and abs(p_lng)>180) then raise exception 'إحداثيات الموقع غير صحيحة'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id;
 if not found then raise exception 'الرحلة غير موجودة'; end if;
 if v_trip.driver_id<>v_uid and not exists(select 1 from public.bus_bookings where id=p_booking_id and trip_id=p_trip_id and customer_id=v_uid and status in ('confirmed','boarded','no_show','cancelled')) then raise exception 'لا تملك صلاحية الإبلاغ عن هذه الرحلة'; end if;
 if v_trip.driver_id=v_uid and p_booking_id is not null and not exists(select 1 from public.bus_bookings where id=p_booking_id and trip_id=p_trip_id) then raise exception 'الحجز غير مرتبط بالرحلة'; end if;
 insert into public.bus_trip_cases(trip_id,booking_id,reporter_id,driver_id,case_type,category,details,current_lat,current_lng)
 values(p_trip_id,p_booking_id,v_uid,v_trip.driver_id,p_case_type,coalesce(nullif(trim(p_category),''),'other'),trim(p_details),p_lat,p_lng) returning id into v_case;
 for v_admin in select user_id from public.platform_admins loop
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(v_admin.user_id,'bus_case_'||v_case::text,'system',case when p_case_type='sos' then '🚨 استغاثة عاجلة من رحلة باص' else 'شكوى جديدة في رحلة باص' end,left(trim(p_details),220),'./bus-admin.html#cases',jsonb_build_object('case_id',v_case,'trip_id',p_trip_id,'type',p_case_type,'lat',p_lat,'lng',p_lng));
 end loop;
 if v_uid<>v_trip.driver_id then v_other:=v_trip.driver_id; else select customer_id into v_other from public.bus_bookings where id=p_booking_id; end if;
 if v_other is not null and v_other<>v_uid then
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(v_other,'bus_case_participant_'||v_case::text,'system',case when p_case_type='sos' then 'استغاثة عاجلة في الرحلة' else 'بلاغ بخصوص الرحلة' end,left(trim(p_details),180),'./bus.html',jsonb_build_object('case_id',v_case,'trip_id',p_trip_id,'type',p_case_type));
 end if;
 return v_case;
end; $$;
create or replace function public.bus_admin_update_case(p_case_id uuid,p_status text,p_note text default null)
returns boolean language plpgsql security definer set search_path='' as $$
declare v_case public.bus_trip_cases;
begin
 if not (select private.is_platform_admin()) then raise exception 'غير مصرح للإدارة'; end if;
 if p_status not in ('acknowledged','in_progress','resolved','closed') then raise exception 'حالة البلاغ غير صحيحة'; end if;
 update public.bus_trip_cases set status=p_status,admin_note=nullif(trim(coalesce(p_note,'')),''),updated_at=now() where id=p_case_id returning * into v_case;
 if not found then return false; end if;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_case.reporter_id,'bus_case_update_'||v_case.id::text||'_'||p_status||'_'||extract(epoch from clock_timestamp())::bigint,'system','تحديث بلاغك في رحلة الباص',case p_status when 'acknowledged' then 'تم استلام البلاغ' when 'in_progress' then 'فريق معارف يتابع البلاغ' when 'resolved' then 'تم التعامل مع البلاغ' else 'تم إغلاق البلاغ' end,'./bus.html',jsonb_build_object('case_id',v_case.id,'status',p_status,'note',p_note));
 return true;
end; $$;