
create or replace function public.process_platform_free_courier_dispatches()
returns integer language plpgsql security definer set search_path=''
as $fn$
declare v record; v_count integer:=0;
begin
 if current_setting('request.jwt.claim.role',true) is distinct from 'service_role'
    and current_user not in ('postgres','supabase_admin') then raise exception 'Service role required' using errcode='42501'; end if;
 for v in
  select r.id from public.service_requests r
  where r.request_type='delivery' and r.status in ('open','in_progress')
   and (
    r.delivery_priority='urgent'
    or (r.status='open' and r.created_at<=now()-interval '30 minutes')
    or exists(select 1 from public.platform_delivery_assignments pa
      join public.platform_delivery_dispatch_attempts da on da.assignment_id=pa.id
      where pa.delivery_request_id=r.id and pa.status='offered'
       and da.outcome='offered' and da.expires_at<=now())
   )
   and exists(select 1 from public.delivery_route_details rd where rd.delivery_request_id=r.id
     and rd.pickup_latitude is not null and rd.pickup_longitude is not null and rd.dropoff_latitude is not null and rd.dropoff_longitude is not null)
   and not exists(select 1 from public.delivery_request_pickup_locations x where x.delivery_request_id=r.id)
   and not exists(select 1 from public.restaurant_external_delivery_dispatch x where x.delivery_request_id=r.id)
   and not exists(select 1 from public.organizations org where org.id=r.organization_id and org.account_type='restaurant')
   and not exists(select 1 from public.delivery_courier_assignments a where a.delivery_request_id=r.id
      and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered'))
   and not exists(select 1 from public.platform_delivery_assignments a where a.delivery_request_id=r.id
      and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer','delivered'))
  order by case when r.delivery_priority='urgent' then 0 else 1 end,r.created_at
  limit 100 for update of r skip locked
 loop
  perform public.dispatch_next_platform_courier(v.id);
  v_count:=v_count+1;
 end loop;
 return v_count;
end;
$fn$;
revoke all on function public.process_platform_free_courier_dispatches() from public,anon,authenticated;
grant execute on function public.process_platform_free_courier_dispatches() to service_role;
