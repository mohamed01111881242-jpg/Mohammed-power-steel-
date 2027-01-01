
do $migration$
declare r record; v_def text; v_old text; v_new text;
begin
 for r in
  select * from (values
   ('public.admin_list_platform_delivery_assignments()','delivery.read'),
   ('public.admin_list_platform_courier_leaves()','couriers.read'),
   ('public.admin_list_courier_zone_groups()','couriers.read'),
   ('public.admin_review_courier_shift_request(uuid,text,text)','couriers.manage'),
   ('public.admin_assign_courier_start_location(uuid,text,uuid,text,double precision,double precision,integer,time without time zone)','couriers.manage'),
   ('public.admin_save_courier_zone_group(text,text,uuid,text,uuid[])','couriers.manage'),
   ('public.admin_toggle_courier_zone(uuid,boolean)','couriers.manage')
  ) as x(signature,permission_key)
 loop
  v_def:=pg_get_functiondef(to_regprocedure(r.signature));
  if v_def is null then raise exception 'Function not found: %',r.signature; end if;
  v_old:='not private.is_platform_admin()';
  if position(v_old in v_def)=0 then raise exception 'Expected platform-admin guard missing in %',r.signature; end if;
  v_new:=format('not public.admin_check_platform_permission(%L)',r.permission_key);
  execute replace(v_def,v_old,v_new);
 end loop;
end
$migration$;

create or replace function public.admin_list_delivery_operations()
returns table(
 request_id uuid,request_title text,request_city text,request_status text,delivery_priority text,
 created_at timestamptz,updated_at timestamptz,delivery_fee_egp numeric,
 company_name text,courier_name text,courier_email text,courier_lane text,
 assignment_status text,assignment_id uuid,attempt_expires_at timestamptz,
 road_distance_km numeric,quoted_delivery_fee_egp numeric
)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if auth.uid() is null or not public.admin_check_platform_permission('delivery.read') then
  raise exception 'Delivery read permission required' using errcode='42501';
 end if;
 return query
 select r.id,r.title,r.city,r.status,r.delivery_priority,r.created_at,r.updated_at,r.delivery_fee_egp,
  accepted.company_name,
  coalesce(company_courier.display_name,platform_courier.display_name),
  coalesce(company_user.email,platform_user.email)::text,
  case when company_assignment.id is not null then 'company'
       when platform_assignment.id is not null then 'platform' else null end,
  coalesce(company_assignment.status,platform_assignment.status),
  coalesce(company_assignment.id,platform_assignment.id),
  coalesce(company_attempt.expires_at,platform_attempt.expires_at),
  round(rd.road_distance_meters::numeric/1000,2),rd.quoted_delivery_fee_egp
 from public.service_requests r
 left join lateral (
  select o.provider_organization_id,org.name as company_name
  from public.offers o join public.organizations org on org.id=o.provider_organization_id
  where o.request_id=r.id and o.status='accepted'
  order by coalesce(o.accepted_at,o.updated_at) desc limit 1
 ) accepted on true
 left join lateral (
  select a.* from public.delivery_courier_assignments a
  where a.delivery_request_id=r.id
  order by a.updated_at desc limit 1
 ) company_assignment on true
 left join lateral (
  select a.* from public.platform_delivery_assignments a
  where a.delivery_request_id=r.id
  order by a.updated_at desc limit 1
 ) platform_assignment on true
 left join public.delivery_courier_profiles company_courier
  on company_courier.courier_user_id=company_assignment.courier_user_id
  and company_courier.organization_id=company_assignment.provider_organization_id
 left join public.platform_courier_profiles platform_courier
  on platform_courier.user_id=platform_assignment.courier_user_id
 left join auth.users company_user on company_user.id=company_assignment.courier_user_id
 left join auth.users platform_user on platform_user.id=platform_assignment.courier_user_id
 left join public.delivery_route_details rd on rd.delivery_request_id=r.id
 left join lateral (
  select d.expires_at from public.delivery_dispatch_attempts d
  where d.assignment_id=company_assignment.id order by d.attempt_number desc limit 1
 ) company_attempt on true
 left join lateral (
  select d.expires_at from public.platform_delivery_dispatch_attempts d
  where d.assignment_id=platform_assignment.id order by d.attempt_number desc limit 1
 ) platform_attempt on true
 where r.request_type='delivery' and r.created_at>now()-interval '90 days'
 order by case when r.status in ('open','in_progress') then 0 else 1 end,
  case when r.delivery_priority='urgent' then 0 else 1 end,r.updated_at desc
 limit 300;
end;
$function$;

create or replace function public.admin_dispatch_next_platform_courier(p_delivery_request_id uuid)
returns jsonb
language plpgsql security definer set search_path=''
as $function$
declare v_result jsonb;
begin
 if auth.uid() is null or not public.admin_check_platform_permission('delivery.manage') then
  raise exception 'Delivery manage permission required' using errcode='42501';
 end if;
 if p_delivery_request_id is null then raise exception 'Delivery request is required'; end if;
 v_result:=public.dispatch_next_platform_courier(p_delivery_request_id);
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'delivery.manual_dispatch_attempt','service_request',p_delivery_request_id,
  jsonb_build_object('result',v_result,'source','supervisor_app'));
 return v_result;
end;
$function$;
