-- Platform-free couriers receive the same route payload contract without reusing company authorization.
create or replace function public.get_platform_courier_delivery_route(p_delivery_request_id uuid)
returns table(
 trip_type text,
 pickup_address text,
 pickup_latitude double precision,
 pickup_longitude double precision,
 dropoff_address text,
 dropoff_latitude double precision,
 dropoff_longitude double precision,
 destination_visible boolean
)
language plpgsql
stable
security definer
set search_path=''
as $$
declare
 v_status text;
 v_route public.delivery_route_details%rowtype;
begin
 select a.status into v_status
 from public.platform_delivery_assignments a
 where a.delivery_request_id=p_delivery_request_id
  and a.courier_user_id=auth.uid()
 order by a.offered_at desc
 limit 1;

 if v_status is null then
  raise exception 'هذه المهمة غير مسندة إلى حسابك' using errcode='42501';
 end if;

 select * into v_route
 from public.delivery_route_details d
 where d.delivery_request_id=p_delivery_request_id;

 if v_route.delivery_request_id is not null then
  return query select
   v_route.trip_type,v_route.pickup_address,v_route.pickup_latitude,v_route.pickup_longitude,
   case when v_status in ('picked_up','heading_to_customer','delivered') then v_route.dropoff_address else null end,
   case when v_status in ('picked_up','heading_to_customer','delivered') then v_route.dropoff_latitude else null end,
   case when v_status in ('picked_up','heading_to_customer','delivered') then v_route.dropoff_longitude else null end,
   (v_status in ('picked_up','heading_to_customer','delivered'));
  return;
 end if;

 return query
 select 'in_city'::text,p.pickup_address,p.pickup_latitude,p.pickup_longitude,
  case when v_status in ('picked_up','heading_to_customer','delivered') then h.dropoff_address else null end,
  case when v_status in ('picked_up','heading_to_customer','delivered') then h.dropoff_latitude else null end,
  case when v_status in ('picked_up','heading_to_customer','delivered') then h.dropoff_longitude else null end,
  (v_status in ('picked_up','heading_to_customer','delivered'))
 from public.delivery_request_pickup_locations p
 join public.service_requests d on d.id=p.delivery_request_id
 left join public.delivery_handoff_details h on h.request_id=coalesce(d.parent_request_id,d.id)
 where p.delivery_request_id=p_delivery_request_id;
end;
$$;

revoke all on function public.get_platform_courier_delivery_route(uuid) from public,anon;
grant execute on function public.get_platform_courier_delivery_route(uuid) to authenticated;
