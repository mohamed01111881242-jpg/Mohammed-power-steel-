
create or replace function private.sync_delivery_request_city_from_route()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
 if new.dropoff_city is not null and length(trim(new.dropoff_city))>0 then
  update public.service_requests set city=coalesce(nullif(trim(city),''),trim(new.dropoff_city)),updated_at=now()
  where id=new.delivery_request_id and (city is null or length(trim(city))=0);
 end if;
 return new;
end;
$fn$;
drop trigger if exists sync_delivery_request_city_from_route on public.delivery_route_details;
create trigger sync_delivery_request_city_from_route
after insert or update of dropoff_city on public.delivery_route_details
for each row execute function private.sync_delivery_request_city_from_route();
