create or replace function public.admin_list_food_order_sla_monitor()
returns table(
 request_id uuid, request_title text, request_status text, restaurant_stage text,
 restaurant_name text, restaurant_city text, created_at timestamptz, food_total numeric,
 delivery_request_id uuid, delivery_status text, courier_name text, courier_status text,
 prep_minutes integer, restaurant_stage_started_at timestamptz, restaurant_ready_at timestamptz,
 delivery_started_at timestamptz, courier_accepted_at timestamptz, picked_up_at timestamptz,
 delivered_at timestamptz, delivery_priority text
)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if (select auth.uid()) is null or not private.is_platform_admin() then
  raise exception 'Platform admin access required' using errcode='42501';
 end if;
 return query
 select r.id,r.title,r.status,op.status,org.name,org.city,r.created_at,
  coalesce(lines.total,0)::numeric,d.id,d.status,
  coalesce(cp.display_name,dcp.display_name,prof.full_name,cu.email::text),
  coalesce(pa.status,ca.status),
  coalesce(op.prep_minutes,20),
  coalesce(op.created_at,r.created_at),
  case when op.status='ready' then op.updated_at else null end,
  case when d.id is not null then d.created_at else null end,
  coalesce(pa.responded_at,ca.responded_at),
  coalesce(pa.picked_up_at,ca.picked_up_at),
  coalesce(pa.delivered_at,ca.delivered_at),
  coalesce(d.delivery_priority,r.delivery_priority,'standard')
 from public.service_requests r
 join public.organizations org on org.id=r.targeted_provider_organization_id and org.account_type='restaurant'
 left join public.restaurant_order_operations op on op.request_id=r.id and op.restaurant_organization_id=org.id
 left join lateral(select sum(i.line_total_egp)::numeric total from public.restaurant_order_items i
  where i.request_id=r.id and i.restaurant_organization_id=org.id) lines on true
 left join public.service_requests d on d.parent_request_id=r.id and d.request_type='delivery'
 left join lateral(select x.* from public.platform_delivery_assignments x
  where x.delivery_request_id=d.id
  order by case when x.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer') then 0 else 1 end,x.updated_at desc limit 1) pa on true
 left join public.platform_courier_profiles cp on cp.user_id=pa.courier_user_id
 left join lateral(select x.* from public.delivery_courier_assignments x
  where x.delivery_request_id=d.id
  order by case when x.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer') then 0 else 1 end,x.updated_at desc limit 1) ca on true
 left join public.delivery_courier_profiles dcp on dcp.organization_id=ca.provider_organization_id and dcp.courier_user_id=ca.courier_user_id
 left join public.profiles prof on prof.id=coalesce(pa.courier_user_id,ca.courier_user_id)
 left join auth.users cu on cu.id=coalesce(pa.courier_user_id,ca.courier_user_id)
 where r.request_type='food_order'
 order by r.created_at desc limit 200;
end;
$function$;
revoke all on function public.admin_list_food_order_sla_monitor() from public, anon;
grant execute on function public.admin_list_food_order_sla_monitor() to authenticated;