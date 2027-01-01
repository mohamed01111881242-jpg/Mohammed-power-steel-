
create or replace function public.get_restaurant_food_order_delivery_status(p_food_order_request_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_org uuid;v_delivery uuid;v_delivery_status text;v_platform_status text;v_company_status text;
 v_courier_name text;v_last_outcome text;v_attempts integer:=0;v_partners jsonb:='[]'::jsonb;
begin
 select r.targeted_provider_organization_id into v_org from public.service_requests r where r.id=p_food_order_request_id and r.request_type='food_order';
 if v_org is null or not private.has_org_role(v_org,array['owner','admin','manager']) then raise exception 'Restaurant manager access required' using errcode='42501'; end if;
 select d.id,d.status into v_delivery,v_delivery_status from public.service_requests d where d.parent_request_id=p_food_order_request_id and d.request_type='delivery' order by d.created_at desc limit 1;
 if v_delivery is null then return jsonb_build_object('state','not_created','company_partners',v_partners); end if;
 select a.status,coalesce(cp.display_name,prof.full_name) into v_platform_status,v_courier_name from public.platform_delivery_assignments a
 left join public.platform_courier_profiles cp on cp.user_id=a.courier_user_id left join public.profiles prof on prof.id=a.courier_user_id
 where a.delivery_request_id=v_delivery order by a.updated_at desc limit 1;
 if v_platform_status is null then
  select a.status,coalesce(dp.display_name,prof.full_name) into v_company_status,v_courier_name from public.delivery_courier_assignments a
  left join public.delivery_courier_profiles dp on dp.organization_id=a.provider_organization_id and dp.courier_user_id=a.courier_user_id
  left join public.profiles prof on prof.id=a.courier_user_id where a.delivery_request_id=v_delivery
  order by case when a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer') then 0 else 1 end,a.updated_at desc limit 1;
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('company_name',o.name,'priority',x.partner_priority,'status',
  case when x.status='pending' and not exists(select 1 from public.delivery_coverage_areas ca where ca.organization_id=x.delivery_organization_id and ca.is_active and lower(trim(ca.city))=lower(trim(d.city))) then 'no_coverage'
   when x.status='pending' and rd.trip_type='intercity' and not exists(select 1 from public.delivery_coverage_areas ca where ca.organization_id=x.delivery_organization_id and ca.is_active and lower(trim(ca.city))=lower(trim(rd.dropoff_city))) then 'no_coverage'
   else x.status end,'responded_at',x.responded_at,'response_notes',x.response_notes) order by x.partner_priority),'[]'::jsonb)
 into v_partners from public.restaurant_external_delivery_dispatch x join public.organizations o on o.id=x.delivery_organization_id
 join public.service_requests d on d.id=x.delivery_request_id left join public.delivery_route_details rd on rd.delivery_request_id=x.delivery_request_id
 where x.delivery_request_id=v_delivery;
 select count(*)::integer into v_attempts from public.platform_delivery_dispatch_attempts where delivery_request_id=v_delivery;
 select outcome into v_last_outcome from public.platform_delivery_dispatch_attempts where delivery_request_id=v_delivery order by attempt_number desc limit 1;
 return jsonb_build_object('state',case
  when v_delivery_status='completed' then 'delivered' when v_delivery_status='cancelled' then 'cancelled'
  when coalesce(v_platform_status,v_company_status) is not null then coalesce(v_platform_status,v_company_status)
  when exists(select 1 from public.restaurant_external_delivery_dispatch x where x.delivery_request_id=v_delivery and x.status='accepted') then 'company_partner_accepted'
  when exists(select 1 from public.restaurant_external_delivery_dispatch x join public.delivery_coverage_areas ca on ca.organization_id=x.delivery_organization_id and ca.is_active and lower(trim(ca.city))=lower(trim((select city from public.service_requests where id=v_delivery))) left join public.delivery_route_details rd on rd.delivery_request_id=v_delivery where x.delivery_request_id=v_delivery and x.status='pending' and (rd.trip_type<>'intercity' or exists(select 1 from public.delivery_coverage_areas dc where dc.organization_id=x.delivery_organization_id and dc.is_active and lower(trim(dc.city))=lower(trim(rd.dropoff_city)))) ) then 'waiting_company_partner'
  else 'waiting_for_courier' end,'delivery_request_id',v_delivery,'delivery_status',v_delivery_status,'platform_assignment_status',v_platform_status,
  'company_assignment_status',v_company_status,'courier_name',v_courier_name,'dispatch_attempts',v_attempts,'last_dispatch_outcome',v_last_outcome,'company_partners',v_partners);
end;
$$;
