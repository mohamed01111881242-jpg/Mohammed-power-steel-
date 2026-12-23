
create or replace function public.bus_admin_save_segment_fare(p_route_id uuid,p_from_stop_id uuid,p_to_stop_id uuid,p_fare_per_seat numeric)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid; v_from integer; v_to integer;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية تعديل أسعار المقاطع'; end if;
 if exists(select 1 from public.bus_trips where route_id=p_route_id and status in ('open','full')) then
  raise exception 'لا يمكن تغيير أسعار هذا الخط أثناء وجود رحلة نشطة؛ السعر يظل ثابتًا طوال الرحلة';
 end if;
 if p_fare_per_seat is null or p_fare_per_seat<=0 then raise exception 'أدخل سعرًا صحيحًا أكبر من صفر'; end if;
 select stop_order into v_from from public.bus_route_stops where id=p_from_stop_id and route_id=p_route_id and is_active and stop_type in ('boarding','both');
 select stop_order into v_to from public.bus_route_stops where id=p_to_stop_id and route_id=p_route_id and is_active and stop_type in ('alighting','both');
 if v_from is null or v_to is null or v_from>=v_to then raise exception 'اختر محطة ركوب ثم محطة نزول لاحقة على نفس الخط'; end if;
 insert into public.bus_route_segment_fares(route_id,from_stop_id,to_stop_id,fare_per_seat,created_by)
 values(p_route_id,p_from_stop_id,p_to_stop_id,p_fare_per_seat,auth.uid())
 on conflict(route_id,from_stop_id,to_stop_id) do update set fare_per_seat=excluded.fare_per_seat,updated_at=now(),created_by=auth.uid()
 returning id into v_id;
 return v_id;
end; $$;

create or replace function public.bus_admin_delete_route_stop(p_stop_id uuid) returns boolean
language plpgsql security definer set search_path=''
as $$
declare v_route_id uuid;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية حذف المحطات'; end if;
 select route_id into v_route_id from public.bus_route_stops where id=p_stop_id;
 if v_route_id is null then return false; end if;
 if exists(select 1 from public.bus_trips where route_id=v_route_id and status in ('open','full')) then
  raise exception 'لا يمكن إيقاف محطة أثناء وجود رحلة نشطة على هذا الخط';
 end if;
 if exists(select 1 from public.bus_bookings where pickup_stop_id=p_stop_id or dropoff_stop_id=p_stop_id)
 or exists(select 1 from public.bus_waitlist where pickup_stop_id=p_stop_id or dropoff_stop_id=p_stop_id) then
  raise exception 'لا يمكن حذف محطة مرتبطة بحجز سابق؛ يمكنك إيقافها فقط بعد انتهاء الرحلات';
 end if;
 update public.bus_route_stops set is_active=false,updated_at=now() where id=p_stop_id;
 delete from public.bus_route_segment_fares where from_stop_id=p_stop_id or to_stop_id=p_stop_id;
 return true;
end; $$;
