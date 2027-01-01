
-- Scoped staff read access for the bus operations workspace.
drop policy if exists bus_staff_read_drivers on public.bus_driver_profiles;
create policy bus_staff_read_drivers on public.bus_driver_profiles
for select to authenticated using (public.admin_check_platform_permission('transport.read'));

drop policy if exists bus_staff_read_trips on public.bus_trips;
create policy bus_staff_read_trips on public.bus_trips
for select to authenticated using (public.admin_check_platform_permission('transport.read'));

drop policy if exists bus_staff_read_bookings on public.bus_bookings;
create policy bus_staff_read_bookings on public.bus_bookings
for select to authenticated using (public.admin_check_platform_permission('transport.read'));

drop policy if exists bus_staff_read_cases on public.bus_trip_cases;
create policy bus_staff_read_cases on public.bus_trip_cases
for select to authenticated using (public.admin_check_platform_permission('transport.read'));

drop policy if exists bus_staff_read_fares on public.bus_fare_rules;
create policy bus_staff_read_fares on public.bus_fare_rules
for select to authenticated using (public.admin_check_platform_permission('transport.read'));

create or replace function public.bus_admin_list_cases()
returns setof public.bus_trip_cases
language plpgsql
security definer
set search_path to ''
as $function$
begin
 if not public.admin_check_platform_permission('transport.read') then raise exception 'لا تملك صلاحية عرض بلاغات الباصات'; end if;
 return query select * from public.bus_trip_cases
 order by case when case_type='sos' and status not in ('resolved','closed') then 0 else 1 end,created_at desc;
end;
$function$;

create or replace function public.bus_admin_list_drivers()
returns table(user_id uuid,full_name text,phone text,vehicle_type text,plate_number text,vehicle_color text,vehicle_seats integer,service_area text,approval_status text,is_active boolean,created_at timestamptz)
language sql
stable
security definer
set search_path to ''
as $function$
 select d.user_id,d.full_name,d.phone,d.vehicle_type,d.plate_number,d.vehicle_color,d.vehicle_seats,d.service_area,d.approval_status,d.is_active,d.created_at
 from public.bus_driver_profiles d
 where public.admin_check_platform_permission('transport.read')
 order by case d.approval_status when 'pending' then 0 when 'approved' then 1 else 2 end,d.created_at desc;
$function$;

create or replace function public.bus_admin_list_fare_rules()
returns setof public.bus_fare_rules
language plpgsql
security definer
set search_path to ''
as $function$
begin
 if not public.admin_check_platform_permission('transport.read') then raise exception 'لا تملك صلاحية عرض تعريفات الباصات'; end if;
 return query select * from public.bus_fare_rules order by service_area,route_label,vehicle_type;
end;
$function$;

create or replace function public.bus_admin_set_driver_status(p_user_id uuid,p_status text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_trip record; v_booking record;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية إدارة سائقي الباصات'; end if;
 if p_status not in ('approved','rejected','suspended') then raise exception 'حالة اعتماد غير صحيحة'; end if;
 update public.bus_driver_profiles set approval_status=p_status,is_active=(p_status='approved'),updated_at=now() where user_id=p_user_id;
 if not found then raise exception 'السائق غير موجود'; end if;
 if p_status in ('rejected','suspended') then
  for v_trip in select id from public.bus_trips where driver_id=p_user_id and status in ('open','full') for update loop
   update public.bus_trips set status='cancelled',ended_at=now(),updated_at=now() where id=v_trip.id;
   for v_booking in select customer_id,id from public.bus_bookings where trip_id=v_trip.id and status='confirmed' for update loop
    update public.bus_bookings set status='cancelled',cancelled_at=now(),updated_at=now() where id=v_booking.id;
    insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
    values(v_booking.customer_id,'bus_trip_cancelled_'||v_booking.id::text,'delivery','تم إلغاء رحلة الباص','تم إلغاء الرحلة بواسطة الإدارة. يرجى اختيار رحلة أخرى.','./bus.html',jsonb_build_object('booking_id',v_booking.id,'trip_id',v_trip.id));
   end loop;
  end loop;
 end if;
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'bus.driver_status_changed','bus_driver',p_user_id,jsonb_build_object('status',p_status));
 return jsonb_build_object('ok',true,'status',p_status);
end;
$function$;

create or replace function public.bus_admin_update_case(p_case_id uuid,p_status text,p_note text default null)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
declare v_case public.bus_trip_cases;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية إدارة بلاغات الباصات'; end if;
 if p_status not in ('acknowledged','in_progress','resolved','closed') then raise exception 'حالة البلاغ غير صحيحة'; end if;
 update public.bus_trip_cases set status=p_status,admin_note=nullif(trim(coalesce(p_note,'')),''),updated_at=now() where id=p_case_id returning * into v_case;
 if not found then return false; end if;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_case.reporter_id,'bus_case_update_'||v_case.id::text||'_'||p_status||'_'||extract(epoch from clock_timestamp())::bigint,'system','تحديث بلاغك في رحلة الباص',
 case p_status when 'acknowledged' then 'تم استلام البلاغ' when 'in_progress' then 'فريق معارف يتابع البلاغ' when 'resolved' then 'تم التعامل مع البلاغ' else 'تم إغلاق البلاغ' end,
 './bus.html',jsonb_build_object('case_id',v_case.id,'status',p_status,'note',p_note));
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'bus.case_status_changed','bus_trip_case',v_case.id,jsonb_build_object('status',p_status,'note',p_note));
 return true;
end;
$function$;

create or replace function public.bus_admin_upsert_fare_rule(
 p_id uuid,p_service_area text,p_route_label text,p_vehicle_type text,
 p_fare_per_seat numeric,p_booking_fee numeric default 0,p_is_active boolean default true
)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare v_id uuid;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية تعديل تعريفات وأسعار الباصات'; end if;
 if length(trim(coalesce(p_service_area,'')))<2 or length(trim(coalesce(p_route_label,'')))<2 or length(trim(coalesce(p_vehicle_type,'')))<2 then raise exception 'أكمل المنطقة وخط السير ونوع العربية'; end if;
 if p_fare_per_seat is null or p_fare_per_seat<1 or p_booking_fee is null or p_booking_fee<0 then raise exception 'السعر أو الرسوم غير صحيحة'; end if;
 if p_id is null then
  insert into public.bus_fare_rules(service_area,route_label,vehicle_type,fare_per_seat,booking_fee,is_active,updated_by)
  values(trim(p_service_area),trim(p_route_label),trim(p_vehicle_type),p_fare_per_seat,p_booking_fee,coalesce(p_is_active,true),auth.uid())
  on conflict(service_area,route_label,vehicle_type) do update
  set fare_per_seat=excluded.fare_per_seat,booking_fee=excluded.booking_fee,is_active=excluded.is_active,updated_by=auth.uid(),updated_at=now()
  returning id into v_id;
 else
  update public.bus_fare_rules set service_area=trim(p_service_area),route_label=trim(p_route_label),vehicle_type=trim(p_vehicle_type),
   fare_per_seat=p_fare_per_seat,booking_fee=p_booking_fee,is_active=coalesce(p_is_active,true),updated_by=auth.uid(),updated_at=now()
  where id=p_id returning id into v_id;
  if v_id is null then raise exception 'تعريفة السعر غير موجودة'; end if;
 end if;
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'bus.fare_rule_saved','bus_fare_rule',v_id,jsonb_build_object('service_area',p_service_area,'route_label',p_route_label,'vehicle_type',p_vehicle_type,'fare_per_seat',p_fare_per_seat,'booking_fee',p_booking_fee,'is_active',p_is_active));
 return v_id;
end;
$function$;

create or replace function public.city_admin_list_service_requests(p_status text default null)
returns table(id uuid,customer_id uuid,customer_name text,customer_phone text,city text,district text,category text,title text,details text,contact_phone text,needed_by date,status text,admin_note text,created_at timestamptz,matched_organization_id uuid)
language plpgsql
stable
security definer
set search_path to ''
as $function$
begin
 if not public.admin_check_platform_permission('city.read') then raise exception 'لا تملك صلاحية عرض طلبات المدينة'; end if;
 return query
 select r.id,r.customer_id,coalesce(p.full_name,'عميل معارف'),p.phone,r.city,r.district,r.category,r.title,r.details,r.contact_phone,r.needed_by,r.status,r.admin_note,r.created_at,r.matched_organization_id
 from public.city_service_requests r left join public.profiles p on p.id=r.customer_id
 where p_status is null or r.status=p_status
 order by r.created_at desc limit 500;
end;
$function$;

create or replace function public.city_admin_list_providers()
returns table(id uuid,name text,account_type text,city text,phone text,whatsapp_phone text)
language plpgsql
security definer
set search_path to ''
as $function$
begin
 if not public.admin_check_platform_permission('city.read') then raise exception 'لا تملك صلاحية عرض مقدمي خدمات المدينة'; end if;
 return query select o.id,o.name,o.account_type,o.city,o.phone,o.whatsapp_phone from public.organizations o
 where o.is_listed=true and (o.city ilike '%العبور%' or coalesce(o.service_areas,'{}'::text[]) && array['العبور الجديدة','العبور']::text[])
 order by case when o.city ilike '%العبور الجديدة%' then 0 else 1 end,o.name;
end;
$function$;

create or replace function public.city_admin_set_request_status(p_request_id uuid,p_status text,p_admin_note text default null)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
declare v_customer uuid; v_title text; v_old_status text;
begin
 if not public.admin_check_platform_permission('city.manage') then raise exception 'لا تملك صلاحية إدارة طلبات المدينة'; end if;
 if p_status not in ('new','reviewing','matched','closed','cancelled') then raise exception 'حالة غير صحيحة'; end if;
 select customer_id,title,status into v_customer,v_title,v_old_status from public.city_service_requests where id=p_request_id for update;
 if not found then return false; end if;
 update public.city_service_requests set status=p_status,admin_note=nullif(trim(coalesce(p_admin_note,'')),''),updated_at=now() where id=p_request_id;
 if v_old_status is distinct from p_status then
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(v_customer,'city_service_status_'||p_request_id::text||'_'||p_status||'_'||extract(epoch from clock_timestamp())::bigint,'system','تحديث طلب الخدمة',
  'تم تحديث حالة طلبك: '||v_title||' — '||case p_status when 'reviewing' then 'قيد المتابعة' when 'matched' then 'تم توفير مقدم خدمة' when 'closed' then 'تم إغلاق الطلب' when 'cancelled' then 'تم إلغاء الطلب' else 'تمت إعادة فتح الطلب' end,
  './obour.html#request-service',jsonb_build_object('request_id',p_request_id,'status',p_status,'admin_note',p_admin_note));
 end if;
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'city.request_status_changed','city_service_request',p_request_id,jsonb_build_object('status',p_status,'note',p_admin_note));
 return true;
end;
$function$;

create or replace function public.city_admin_match_provider(p_request_id uuid,p_organization_id uuid,p_admin_note text default null)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
declare v_request public.city_service_requests; v_org public.organizations;
begin
 if not public.admin_check_platform_permission('city.manage') then raise exception 'لا تملك صلاحية ترشيح مقدم خدمة'; end if;
 select * into v_request from public.city_service_requests where id=p_request_id for update;
 if not found then raise exception 'طلب الخدمة غير موجود'; end if;
 select * into v_org from public.organizations where id=p_organization_id and is_listed=true;
 if not found then raise exception 'مقدم الخدمة غير موجود أو غير معلن'; end if;
 update public.city_service_requests set matched_organization_id=v_org.id,status='matched',admin_note=nullif(trim(coalesce(p_admin_note,'')),''),updated_at=now() where id=p_request_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_request.customer_id,'city_provider_match_'||v_request.id::text||'_'||extract(epoch from clock_timestamp())::bigint,'system','تم ترشيح مقدم خدمة لطلبك',
 'تم ترشيح '||v_org.name||' لطلبك. يمكنك التواصل معه من خلال بياناته في معارف.','./obour.html#request-service',
 jsonb_build_object('request_id',v_request.id,'organization_id',v_org.id,'organization_name',v_org.name,'phone',v_org.phone,'whatsapp_phone',v_org.whatsapp_phone));
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'city.provider_matched','city_service_request',p_request_id,jsonb_build_object('organization_id',p_organization_id,'organization_name',v_org.name));
 return true;
end;
$function$;
