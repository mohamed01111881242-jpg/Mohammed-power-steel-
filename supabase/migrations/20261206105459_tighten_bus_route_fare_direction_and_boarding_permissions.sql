
create or replace function public.bus_admin_save_segment_fare(p_route_id uuid,p_from_stop_id uuid,p_to_stop_id uuid,p_fare_per_seat numeric)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid; v_from integer; v_to integer;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية تعديل أسعار المقاطع'; end if;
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
revoke all on function public.bus_close_boarding(uuid) from public,anon;
grant execute on function public.bus_close_boarding(uuid) to authenticated;
