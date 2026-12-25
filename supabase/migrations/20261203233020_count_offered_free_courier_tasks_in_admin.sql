
create or replace function public.admin_list_platform_couriers()
returns table(user_id uuid,display_name text,phone text,vehicle_type text,service_areas text[],
 approval_status text,is_available boolean,current_city text,last_seen_at timestamptz,
 current_latitude double precision,current_longitude double precision,active_tasks bigint,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $fn$
begin
 if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
 return query
 select p.user_id,p.display_name,p.phone,p.vehicle_type,p.service_areas,p.approval_status,
  coalesce(pr.is_available,false),pr.current_city,pr.last_seen_at,pr.current_latitude,pr.current_longitude,
  (select count(*) from public.platform_delivery_assignments a where a.courier_user_id=p.user_id
   and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')),
  p.created_at
 from public.platform_courier_profiles p
 left join public.platform_courier_presence pr on pr.user_id=p.user_id
 order by case p.approval_status when 'pending' then 0 when 'approved' then 1 else 2 end,p.created_at desc;
end;
$fn$;
revoke all on function public.admin_list_platform_couriers() from public,anon;
grant execute on function public.admin_list_platform_couriers() to authenticated;
