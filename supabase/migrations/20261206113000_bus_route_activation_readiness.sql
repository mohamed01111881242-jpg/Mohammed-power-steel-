-- Require complete stops and exact segment fares before a bus route can be activated.
create or replace function public.bus_admin_set_route_active(p_route_id uuid, p_is_active boolean)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
declare
 v_route public.bus_routes;
 v_stop_count integer;
 v_first public.bus_route_stops;
 v_last public.bus_route_stops;
 v_missing_fares integer;
begin
 if not public.admin_check_platform_permission('transport.manage') then
  raise exception 'لا تملك صلاحية إدارة خطوط السير';
 end if;
 select * into v_route from public.bus_routes where id=p_route_id for update;
 if not found then raise exception 'خط السير غير موجود'; end if;

 if not coalesce(p_is_active,false) then
  if exists(select 1 from public.bus_trips where route_id=p_route_id and status in ('open','full')) then
   raise exception 'أنه الرحلات النشطة قبل إيقاف الخط';
  end if;
  update public.bus_routes set is_active=false,updated_at=now() where id=p_route_id;
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'bus.route_deactivated','bus_route',p_route_id,jsonb_build_object('route_name',v_route.route_name));
  return true;
 end if;

 if nullif(trim(coalesce(v_route.route_group_name,'')),'') is null then raise exception 'أضف اسم مجموعة الخط قبل التفعيل'; end if;
 if v_route.direction not in ('outbound','return') then raise exception 'حدد اتجاه الخط ذهاب أو عودة'; end if;
 if not exists(select 1 from public.bus_fare_rules where id=v_route.fare_rule_id and is_active) then raise exception 'التعريفة المرتبطة بالخط غير نشطة'; end if;

 select count(*) into v_stop_count from public.bus_route_stops where route_id=p_route_id and is_active;
 if v_stop_count < 2 then raise exception 'أضف محطتين فعالتين على الأقل قبل التفعيل'; end if;
 select * into v_first from public.bus_route_stops where route_id=p_route_id and is_active order by stop_order asc limit 1;
 select * into v_last from public.bus_route_stops where route_id=p_route_id and is_active order by stop_order desc limit 1;
 if v_first.stop_type not in ('boarding','both') then raise exception 'أول محطة يجب أن تسمح بركوب الركاب'; end if;
 if v_last.stop_type not in ('alighting','both') then raise exception 'آخر محطة يجب أن تسمح بنزول الركاب'; end if;

 if exists(select 1 from (select expected_minutes_from_start,lag(expected_minutes_from_start) over(order by stop_order) previous_minutes from public.bus_route_stops where route_id=p_route_id and is_active) t where previous_minutes is not null and expected_minutes_from_start<previous_minutes) then
  raise exception 'راجع أزمنة المحطات؛ يجب ألا يقل زمن محطة لاحقة عن السابقة';
 end if;

 select count(*) into v_missing_fares
 from public.bus_route_stops b join public.bus_route_stops a on a.route_id=b.route_id and a.is_active and a.stop_order>b.stop_order
 where b.route_id=p_route_id and b.is_active and b.stop_type in ('boarding','both') and a.stop_type in ('alighting','both')
 and not exists(select 1 from public.bus_route_segment_fares f where f.route_id=p_route_id and f.from_stop_id=b.id and f.to_stop_id=a.id and f.fare_per_seat>0);
 if v_missing_fares>0 then raise exception 'لا يمكن تفعيل الخط: توجد % رحلة بين محطتي ركوب ونزول بدون سعر معتمد',v_missing_fares; end if;

 if v_route.paired_route_id is not null and not exists(select 1 from public.bus_routes p where p.id=v_route.paired_route_id and p.paired_route_id=v_route.id and p.service_area=v_route.service_area and p.route_group_name=v_route.route_group_name and p.direction<>v_route.direction) then
  raise exception 'راجع ربط خط الذهاب بخط العودة؛ الربط غير متبادل أو الاتجاه غير صحيح';
 end if;

 update public.bus_routes set is_active=true,updated_at=now() where id=p_route_id;
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'bus.route_activated','bus_route',p_route_id,jsonb_build_object('route_name',v_route.route_name,'stop_count',v_stop_count,'missing_fares',v_missing_fares));
 return true;
end;
$function$;
