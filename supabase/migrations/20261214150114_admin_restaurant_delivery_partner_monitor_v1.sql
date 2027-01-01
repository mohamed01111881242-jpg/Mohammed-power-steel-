
create or replace function public.admin_list_restaurant_delivery_partner_status()
returns table(food_order_request_id uuid,company_partners jsonb)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null or not private.is_platform_admin() then
  raise exception 'Platform admin access required' using errcode='42501';
 end if;
 return query
 select f.id,
  coalesce(jsonb_agg(jsonb_build_object('company_name',o.name,'priority',x.partner_priority,'status',
   case
    when x.status='pending' and not exists(select 1 from public.delivery_coverage_areas ca where ca.organization_id=x.delivery_organization_id and ca.is_active and lower(trim(ca.city))=lower(trim(d.city))) then 'no_coverage'
    when x.status='pending' and rd.trip_type='intercity' and not exists(select 1 from public.delivery_coverage_areas ca where ca.organization_id=x.delivery_organization_id and ca.is_active and lower(trim(ca.city))=lower(trim(rd.dropoff_city))) then 'no_coverage'
    else x.status end,
   'responded_at',x.responded_at,'response_notes',x.response_notes) order by x.partner_priority) filter(where x.id is not null),'[]'::jsonb)
 from public.service_requests f
 join public.service_requests d on d.parent_request_id=f.id and d.request_type='delivery'
 left join public.restaurant_external_delivery_dispatch x on x.delivery_request_id=d.id
 left join public.organizations o on o.id=x.delivery_organization_id
 left join public.delivery_route_details rd on rd.delivery_request_id=d.id
 where f.request_type='food_order'
 group by f.id;
end;
$$;
revoke all on function public.admin_list_restaurant_delivery_partner_status() from public,anon;
grant execute on function public.admin_list_restaurant_delivery_partner_status() to authenticated;
