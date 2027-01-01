
create or replace function public.get_restaurant_food_order_delivery_status(p_food_order_request_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare
 v_org uuid; v_delivery uuid; v_delivery_status text; v_platform_status text;
 v_company_status text; v_courier_name text; v_last_outcome text; v_attempts integer:=0;
 v_company_partners jsonb:='[]'::jsonb; v_company_accepted boolean:=false; v_company_pending boolean:=false;
 v_city text; v_dropoff_city text; v_trip_type text;
begin
 select r.targeted_provider_organization_id,r.city into v_org,v_city
 from public.service_requests r
 where r.id=p_food_order_request_id and r.request_type='food_order';
 if v_org is null or not private.has_org_role(v_org,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 select d.id,d.status into v_delivery,v_delivery_status
 from public.service_requests d
 where d.parent_request_id=p_food_order_request_id and d.request_type='delivery'
 order by d.created_at desc limit 1;
 if v_delivery is null then return jsonb_build_object('state','not_created','company_partners','[]'::jsonb); end if;
 select rd.dropoff_city,rd.trip_type into v_dropoff_city,v_trip_type
 from public.delivery_route_details rd where rd.delivery_request_id=v_delivery;
 select coalesce(jsonb_agg(jsonb_build_object(
   'company_name',o.name,'priority',x.partner_priority,
   'status',case
    when x.status='pending' and not exists(select 1 from public.delivery_coverage_areas ca
      where ca.organization_id=x.delivery_organization_id and ca.is_active and lower(trim(ca.city))=lower(trim(v_city))) then 'no_coverage'
    when x.status='pending' and v_trip_type='intercity' and not exists(select 1 from public.delivery_coverage_areas ca
      where ca.organization_id=x.delivery_organization_id and ca.is_active and lower(trim(ca.city))=lower(trim(v_dropoff_city))) then 'no_coverage'
    else x.status end,
   'responded_at',x.responded_at,'response_notes',x.response_notes
  ) order by x.partner_priority),'[]'::jsonb)
 into v_company_partners
 from public.restaurant_external_delivery_dispatch x
 join public.organizations o on o.id=x.delivery_organization_id
 where x.delivery_request_id=v_delivery;
 select exists(select 1 from public.restaurant_external_delivery_dispatch x
  where x.delivery_request_id=v_delivery and x.status='accepted'),
  exists(select 1 from public.restaurant_external_delivery_dispatch x
  where x.delivery_request_id=v_delivery and x.status='pending'
   and exists(select 1 from public.delivery_coverage_areas ca where ca.organization_id=x.delivery_organization_id
    and ca.is_active and lower(trim(ca.city))=lower(trim(v_city)))
   and (v_trip_type<>'intercity' or exists(select 1 from public.delivery_coverage_areas ca
    where ca.organization_id=x.delivery_organization_id and ca.is_active and lower(trim(ca.city))=lower(trim(v_dropoff_city)))))
 into v_company_accepted,v_company_pending;
 select a.status,coalesce(cp.display_name,prof.full_name)
 into v_platform_status,v_courier_name
 from public.platform_delivery_assignments a
 left join public.platform_courier_profiles cp on cp.user_id=a.courier_user_id
 left join public.profiles prof on prof.id=a.courier_user_id
 where a.delivery_request_id=v_delivery
 order by a.updated_at desc limit 1;
 if v_platform_status is null then
  select a.status,coalesce(dp.display_name,prof.full_name)
  into v_company_status,v_courier_name
  from public.delivery_courier_assignments a
  left join public.delivery_courier_profiles dp on dp.organization_id=a.provider_organization_id and dp.courier_user_id=a.courier_user_id
  left join public.profiles prof on prof.id=a.courier_user_id
  where a.delivery_request_id=v_delivery
  order by case when a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer') then 0 else 1 end,a.updated_at desc limit 1;
 end if;
 select count(*)::integer into v_attempts from public.platform_delivery_dispatch_attempts where delivery_request_id=v_delivery;
 select outcome into v_last_outcome from public.platform_delivery_dispatch_attempts
 where delivery_request_id=v_delivery order by attempt_number desc limit 1;
 return jsonb_build_object('state',case
   when v_delivery_status='completed' then 'delivered'
   when v_delivery_status='cancelled' then 'cancelled'
   when coalesce(v_platform_status,v_company_status) is not null then coalesce(v_platform_status,v_company_status)
   when v_company_accepted then 'company_partner_accepted'
   when v_company_pending then 'waiting_company_partner'
   else 'waiting_for_courier' end,
  'delivery_request_id',v_delivery,'delivery_status',v_delivery_status,
  'platform_assignment_status',v_platform_status,'company_assignment_status',v_company_status,
  'courier_name',v_courier_name,'dispatch_attempts',v_attempts,'last_dispatch_outcome',v_last_outcome,
  'company_partners',v_company_partners);
end;
$$;
