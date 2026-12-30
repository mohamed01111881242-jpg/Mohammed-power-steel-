
create or replace function private.validate_bus_trip_route_stops()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_start_type text; v_end_type text; v_count integer;
begin
 if new.route_id is null then return new; end if;
 select count(*) into v_count from public.bus_route_stops where route_id=new.route_id and is_active;
 select stop_type into v_start_type from public.bus_route_stops where route_id=new.route_id and is_active order by stop_order limit 1;
 select stop_type into v_end_type from public.bus_route_stops where route_id=new.route_id and is_active order by stop_order desc limit 1;
 if v_count<2 then raise exception 'خط السير يحتاج محطتي بداية ونهاية على الأقل'; end if;
 if v_start_type not in ('boarding','both') then raise exception 'أول محطة في الخط يجب أن تسمح بالركوب'; end if;
 if v_end_type not in ('alighting','both') then raise exception 'آخر محطة في الخط يجب أن تسمح بالنزول'; end if;
 return new;
end; $$;
drop trigger if exists bus_trips_validate_route_stops on public.bus_trips;
create trigger bus_trips_validate_route_stops before insert or update of route_id on public.bus_trips
for each row execute function private.validate_bus_trip_route_stops();
revoke all on function private.validate_bus_trip_route_stops() from public,anon,authenticated;
