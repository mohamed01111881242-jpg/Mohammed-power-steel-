-- Require complete stops and exact segment fares before a bus route can be activated.
create or replace function public.bus_admin_set_route_active(p_route_id uuid, p_is_active boolean)
returns boolean language plpgsql security definer set search_path to ''
as $function$
declare v_route public.bus_routes; v_stop_count integer; v_first public.bus_route_stops; v_last public.bus_route_stops; v_missing_fares integer;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية إدارة خطوط السير'; end if;
 select * into v_route from public.bus_routes where id=p_route_id for update;
 if not found then raise exception 'خط السير غير موجود'; end if;
 if not coalesce(p_is_active,false) then
  if exists(select 1 from public.bus_trips where route_id=p_route_id and status in ('open','full')) then raise exception 'أنه الرحلات النشطة قبل إيقاف الخط'; end if;
  update public.bus_routes set is_active=false,updated_at=now() where id=p_route_id;
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details) values(auth.uid(),'bus.route_deactivated','bus_route',p_route_id,jsonb_build_object('route_name',v_route.route_name));
  return true;
 end if;
 if nullif(trim(coalesce(v_route.route_group_name,'')),'') is null then raise exception 'أضف اسم مجموعة الخط قبل التفعيل'; end if;
 if v_route.direction not in ('outbound','return') then raise exception 'حدد اتجاه الخط ذهاب أو عودة'; end if;
 if not exists(select 1 from public.bus_fare_rules where id=v_route.fare_rule_id and is_active) then raise exception 'التعريفة المرتبطة بالخط غير نشطة'; end if;
 select count(*) into v_stop_count from public.bus_route_stops where route_id=p_route_id and is_active;
 if v_stop_count<2 then raise exception 'أضف محطتين فعالتين على الأقل قبل التفعيل'; end if;
 select * into v_first from public.bus_route_stops where route_id=p_route_id and is_active order by stop_order asc limit 1;
 select * into v_last from public.bus_route_stops where route_id=p_route_id and is_active order by stop_order desc limit 1;
 if v_first.stop_type not in ('boarding','both') then raise exception 'أول محطة يجب أن تسمح بركوب الركاب'; end if;
 if v_last.stop_type not in ('alighting','both') then raise exception 'آخر محطة يجب أن تسمح بنزول الركاب'; end if;
 if exists(select 1 from (select expected_minutes_from_start,lag(expected_minutes_from_start) over(order by stop_order) previous_minutes from public.bus_route_stops where route_id=p_route_id and is_active) t where previous_minutes is not null and expected_minutes_from_start<previous_minutes) then raise exception 'راجع أزمنة المحطات؛ يجب ألا يقل زمن محطة لاحقة عن السابقة'; end if;
 select count(*) into v_missing_fares from public.bus_route_stops b join public.bus_route_stops a on a.route_id=b.route_id and a.is_active and a.stop_order>b.stop_order
 where b.route_id=p_route_id and b.is_active and b.stop_type in ('boarding','both') and a.stop_type in ('alighting','both')
 and not exists(select 1 from public.bus_route_segment_fares f where f.route_id=p_route_id and f.from_stop_id=b.id and f.to_stop_id=a.id and f.fare_per_seat>0);
 if v_missing_fares>0 then raise exception 'لا يمكن تفعيل الخط: توجد % رحلة بين محطتي ركوب ونزول بدون سعر معتمد',v_missing_fares; end if;
 if v_route.paired_route_id is not null and not exists(select 1 from public.bus_routes p where p.id=v_route.paired_route_id and p.paired_route_id=v_route.id and p.service_area=v_route.service_area and p.route_group_name=v_route.route_group_name and p.direction<>v_route.direction) then raise exception 'راجع ربط خط الذهاب بخط العودة؛ الربط غير متبادل أو الاتجاه غير صحيح'; end if;
 update public.bus_routes set is_active=true,updated_at=now() where id=p_route_id;
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details) values(auth.uid(),'bus.route_activated','bus_route',p_route_id,jsonb_build_object('route_name',v_route.route_name,'stop_count',v_stop_count,'missing_fares',v_missing_fares));
 return true;
end;$function$;

create or replace function public.bus_admin_save_route_stop(p_route_id uuid,p_stop_order integer,p_stop_name text,p_district_name text,p_stop_type text,p_lat double precision,p_lng double precision,p_expected_minutes integer default 0)
returns uuid language plpgsql security definer set search_path to ''
as $function$
declare v_id uuid;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية إدارة محطات الباصات'; end if;
 if not exists(select 1 from public.bus_routes where id=p_route_id and not is_active) then raise exception 'أوقف الخط أولًا قبل تعديل محطاته، ثم أعد اعتماده بعد المراجعة'; end if;
 if exists(select 1 from public.bus_trips where route_id=p_route_id and status in ('open','full')) then raise exception 'لا يمكن تعديل المحطات أثناء وجود رحلة نشطة على هذا الخط'; end if;
 if p_stop_order is null or p_stop_order<1 or nullif(trim(coalesce(p_stop_name,'')),'') is null or nullif(trim(coalesce(p_district_name,'')),'') is null or p_stop_type not in ('boarding','alighting','both') or p_lat is null or p_lng is null or abs(p_lat)>90 or abs(p_lng)>180 or coalesce(p_expected_minutes,0)<0 then raise exception 'راجع اسم المحطة والحي والترتيب والموقع'; end if;
 insert into public.bus_route_stops(route_id,stop_order,stop_name,district_name,stop_type,lat,lng,expected_minutes_from_start) values(p_route_id,p_stop_order,trim(p_stop_name),trim(p_district_name),p_stop_type,p_lat,p_lng,coalesce(p_expected_minutes,0))
 on conflict(route_id,stop_order) do update set stop_name=excluded.stop_name,district_name=excluded.district_name,stop_type=excluded.stop_type,lat=excluded.lat,lng=excluded.lng,expected_minutes_from_start=excluded.expected_minutes_from_start,is_active=true,updated_at=now() returning id into v_id;
 return v_id;
end;$function$;

create or replace function public.bus_admin_save_segment_fare(p_route_id uuid,p_from_stop_id uuid,p_to_stop_id uuid,p_fare_per_seat numeric)
returns uuid language plpgsql security definer set search_path to ''
as $function$
declare v_id uuid; v_from integer; v_to integer;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية تعديل أسعار المقاطع'; end if;
 if not exists(select 1 from public.bus_routes where id=p_route_id and not is_active) then raise exception 'أوقف الخط أولًا قبل تعديل الأسعار، ثم أعد اعتماده بعد المراجعة'; end if;
 if exists(select 1 from public.bus_trips where route_id=p_route_id and status in ('open','full')) then raise exception 'لا يمكن تغيير أسعار هذا الخط أثناء وجود رحلة نشطة؛ السعر يظل ثابتًا طوال الرحلة'; end if;
 if p_fare_per_seat is null or p_fare_per_seat<=0 then raise exception 'أدخل سعرًا صحيحًا أكبر من صفر'; end if;
 select stop_order into v_from from public.bus_route_stops where id=p_from_stop_id and route_id=p_route_id and is_active and stop_type in ('boarding','both');
 select stop_order into v_to from public.bus_route_stops where id=p_to_stop_id and route_id=p_route_id and is_active and stop_type in ('alighting','both');
 if v_from is null or v_to is null or v_from>=v_to then raise exception 'اختر محطة ركوب ثم محطة نزول لاحقة على نفس الخط'; end if;
 insert into public.bus_route_segment_fares(route_id,from_stop_id,to_stop_id,fare_per_seat,created_by) values(p_route_id,p_from_stop_id,p_to_stop_id,p_fare_per_seat,auth.uid())
 on conflict(route_id,from_stop_id,to_stop_id) do update set fare_per_seat=excluded.fare_per_seat,updated_at=now(),created_by=auth.uid() returning id into v_id;
 return v_id;
end;$function$;

create or replace function public.bus_admin_delete_route_stop(p_stop_id uuid)
returns boolean language plpgsql security definer set search_path to ''
as $function$
declare v_route_id uuid;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية حذف المحطات'; end if;
 select route_id into v_route_id from public.bus_route_stops where id=p_stop_id;
 if v_route_id is null then return false; end if;
 if not exists(select 1 from public.bus_routes where id=v_route_id and not is_active) then raise exception 'أوقف الخط أولًا قبل إيقاف محطة'; end if;
 if exists(select 1 from public.bus_trips where route_id=v_route_id and status in ('open','full')) then raise exception 'لا يمكن إيقاف محطة أثناء وجود رحلة نشطة على هذا الخط'; end if;
 if exists(select 1 from public.bus_bookings where pickup_stop_id=p_stop_id or dropoff_stop_id=p_stop_id) or exists(select 1 from public.bus_waitlist where pickup_stop_id=p_stop_id or dropoff_stop_id=p_stop_id) then raise exception 'لا يمكن حذف محطة مرتبطة بحجز سابق؛ يمكنك إيقافها فقط بعد انتهاء الرحلات'; end if;
 update public.bus_route_stops set is_active=false,updated_at=now() where id=p_stop_id;
 delete from public.bus_route_segment_fares where from_stop_id=p_stop_id or to_stop_id=p_stop_id;
 return true;
end;$function$;

-- Prevent changing live route identity or direction/pair metadata without deactivation.
create or replace function public.bus_admin_save_route(p_fare_rule_id uuid,p_route_name text,p_description text default null,p_is_active boolean default true)
returns uuid language plpgsql security definer set search_path to ''
as $function$
declare v_id uuid; v_fare public.bus_fare_rules; v_existing public.bus_routes;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية إدارة خطوط السير'; end if;
 if nullif(trim(coalesce(p_route_name,'')),'') is null then raise exception 'اكتب اسم خط السير'; end if;
 select * into v_fare from public.bus_fare_rules where id=p_fare_rule_id for update;
 if not found then raise exception 'التعريفة المرتبطة غير موجودة'; end if;
 select * into v_existing from public.bus_routes where fare_rule_id=p_fare_rule_id for update;
 if found and v_existing.is_active and (v_existing.route_name is distinct from trim(p_route_name) or v_existing.description is distinct from nullif(trim(coalesce(p_description,'')),'')) then
  raise exception 'أوقف الخط أولًا قبل تعديل اسمه أو وصفه';
 end if;
 -- This save RPC never activates or deactivates. Only bus_admin_set_route_active can change activation state.
 insert into public.bus_routes(fare_rule_id,service_area,route_name,description,is_active,created_by)
 values(p_fare_rule_id,v_fare.service_area,trim(p_route_name),nullif(trim(coalesce(p_description,'')),''),false,auth.uid())
 on conflict(fare_rule_id) do update set service_area=excluded.service_area,route_name=excluded.route_name,description=excluded.description,updated_at=now()
 returning id into v_id;
 update public.bus_fare_rules set route_label=trim(p_route_name),updated_at=now(),updated_by=auth.uid() where id=p_fare_rule_id;
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'bus.route_saved','bus_route',v_id,jsonb_build_object('fare_rule_id',p_fare_rule_id,'route_name',p_route_name));
 return v_id;
end;$function$;

create or replace function public.bus_admin_set_route_direction(p_route_id uuid,p_route_group_name text,p_direction text,p_paired_route_id uuid default null)
returns boolean language plpgsql security definer set search_path to ''
as $function$
declare v_route public.bus_routes; v_pair public.bus_routes;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية تعديل اتجاه الخط'; end if;
 if p_direction not in ('outbound','return') then raise exception 'اتجاه الخط غير صحيح'; end if;
 if nullif(trim(p_route_group_name),'') is null then raise exception 'اكتب اسم مجموعة الخط ذهاب وعودة'; end if;
 select * into v_route from public.bus_routes where id=p_route_id for update;
 if not found then raise exception 'الخط غير موجود'; end if;
 if v_route.is_active and (v_route.route_group_name is distinct from trim(p_route_group_name) or v_route.direction is distinct from p_direction or v_route.paired_route_id is distinct from p_paired_route_id) then
  raise exception 'أوقف الخط أولًا قبل تغيير مجموعة الخط أو اتجاهه أو ربطه';
 end if;
 if v_route.paired_route_id is not null and v_route.paired_route_id is distinct from p_paired_route_id then
  select * into v_pair from public.bus_routes where id=v_route.paired_route_id for update;
  if found and v_pair.is_active then raise exception 'أوقف خط الاتجاه العكسي القديم قبل فك الارتباط أو تغييره'; end if;
  update public.bus_routes set paired_route_id=null,updated_at=now() where id=v_route.paired_route_id and paired_route_id=p_route_id;
 end if;
 if p_paired_route_id is not null then
  select * into v_pair from public.bus_routes where id=p_paired_route_id for update;
  if not found or v_pair.id=p_route_id then raise exception 'خط العودة/الذهاب المرتبط غير صالح'; end if;
  if v_pair.paired_route_id is not null and v_pair.paired_route_id is distinct from p_route_id then raise exception 'خط الاتجاه العكسي مرتبط بالفعل بخط آخر؛ راجع الربط أولًا'; end if;
  if v_pair.is_active and (v_pair.paired_route_id is distinct from p_route_id or v_pair.route_group_name is distinct from trim(p_route_group_name) or v_pair.direction=p_direction or v_pair.service_area is distinct from v_route.service_area) then raise exception 'أوقف خط الاتجاه العكسي قبل تغيير ربطه أو بيانات مجموعة الخط'; end if;
  if v_pair.route_group_name is distinct from trim(p_route_group_name) then raise exception 'يجب أن يكون الخطان داخل نفس مجموعة الذهاب والعودة'; end if;
  if v_pair.direction=p_direction then raise exception 'الخط المرتبط يجب أن يكون في الاتجاه العكسي'; end if;
  if v_pair.service_area<>v_route.service_area then raise exception 'الخط المرتبط يجب أن يكون في نفس منطقة التشغيل'; end if;
  update public.bus_routes set paired_route_id=p_route_id,updated_at=now() where id=v_pair.id;
 end if;
 update public.bus_routes set route_group_name=trim(p_route_group_name),direction=p_direction,paired_route_id=p_paired_route_id,updated_at=now() where id=p_route_id;
 return true;
end;$function$;

-- Restrict administrative route RPCs to authenticated callers.
-- Each function still performs its own transport.manage authorization check.
REVOKE ALL ON FUNCTION public.bus_admin_set_route_active(uuid, boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.bus_admin_set_route_active(uuid, boolean) TO authenticated;

REVOKE ALL ON FUNCTION public.bus_admin_save_route_stop(uuid, integer, text, text, text, double precision, double precision, integer) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.bus_admin_save_route_stop(uuid, integer, text, text, text, double precision, double precision, integer) TO authenticated;

REVOKE ALL ON FUNCTION public.bus_admin_save_segment_fare(uuid, uuid, uuid, numeric) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.bus_admin_save_segment_fare(uuid, uuid, uuid, numeric) TO authenticated;

REVOKE ALL ON FUNCTION public.bus_admin_delete_route_stop(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.bus_admin_delete_route_stop(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.bus_admin_save_route(uuid, text, text, boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.bus_admin_save_route(uuid, text, text, boolean) TO authenticated;

REVOKE ALL ON FUNCTION public.bus_admin_set_route_direction(uuid, text, text, uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.bus_admin_set_route_direction(uuid, text, text, uuid) TO authenticated;
