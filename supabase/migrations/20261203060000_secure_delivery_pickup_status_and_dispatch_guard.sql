create or replace function public.get_delivery_assignment_status(p_delivery_request_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_org uuid;
  v_result jsonb;
begin
  select o.provider_organization_id into v_org
  from public.offers o
  join public.organizations org
    on org.id = o.provider_organization_id
   and org.account_type = 'delivery_company'
  where o.request_id = p_delivery_request_id
    and o.status = 'accepted'
  order by o.updated_at desc
  limit 1;

  if v_org is null
     or not private.has_org_role(v_org, array['owner','admin','manager']) then
    raise exception 'Delivery company manager access required' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'assignment_id', a.id,
    'courier_user_id', a.courier_user_id,
    'courier_email', u.email,
    'status', a.status,
    'offered_at', a.offered_at,
    'updated_at', a.updated_at,
    'pickup_ready_at', p.ready_at,
    'pickup_latitude', p.pickup_latitude,
    'pickup_longitude', p.pickup_longitude
  )
  into v_result
  from public.delivery_courier_assignments a
  left join auth.users u on u.id = a.courier_user_id
  left join public.delivery_request_pickup_locations p
    on p.delivery_request_id = a.delivery_request_id
  where a.delivery_request_id = p_delivery_request_id
    and a.provider_organization_id = v_org;

  if v_result is null then
    select jsonb_build_object(
      'pickup_ready_at', p.ready_at,
      'pickup_latitude', p.pickup_latitude,
      'pickup_longitude', p.pickup_longitude
    )
    into v_result
    from public.delivery_request_pickup_locations p
    where p.delivery_request_id = p_delivery_request_id;
  end if;

  return coalesce(v_result, '{}'::jsonb);
end;
$function$;

revoke all on function public.get_delivery_assignment_status(uuid) from public, anon;
grant execute on function public.get_delivery_assignment_status(uuid) to authenticated;
