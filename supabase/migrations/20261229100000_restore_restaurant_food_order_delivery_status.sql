-- Restore the restaurant-facing delivery status RPC consumed by restaurant.html.
-- This endpoint intentionally returns operational status only, never customer handoff data.
create or replace function public.get_restaurant_food_order_delivery_status(
  p_food_order_request_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_restaurant_organization_id uuid;
  v_accepted_restaurant_count integer;
  v_delivery_request_id uuid;
  v_delivery_status text;
  v_assignment_status text;
  v_courier_name text;
  v_company_partners jsonb := '[]'::jsonb;
  v_dispatch_attempts integer := 0;
  v_state text;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select count(distinct o.provider_organization_id)::integer
    into v_accepted_restaurant_count
  from public.offers o
  join public.service_requests r on r.id = o.request_id
  where r.id = p_food_order_request_id
    and r.request_type = 'food_order'
    and o.status = 'accepted';

  if v_accepted_restaurant_count <> 1 then
    raise exception 'Exactly one accepted restaurant is required for delivery status';
  end if;

  select o.provider_organization_id
    into v_restaurant_organization_id
  from public.offers o
  where o.request_id = p_food_order_request_id
    and o.status = 'accepted'
  limit 1;

  if v_restaurant_organization_id is null
     or not private.has_org_role(
       v_restaurant_organization_id,
       array['owner','admin','manager']
     )
     or not exists (
       select 1
       from public.offers o
       where o.request_id = p_food_order_request_id
         and o.provider_organization_id = v_restaurant_organization_id
         and o.status = 'accepted'
     ) then
    raise exception 'Restaurant manager access required' using errcode = '42501';
  end if;

  select r.id, r.status
    into v_delivery_request_id, v_delivery_status
  from public.service_requests r
  where r.parent_request_id = p_food_order_request_id
    and r.request_type = 'delivery'
  limit 1;

  if v_delivery_request_id is null then
    return jsonb_build_object(
      'state', 'not_created',
      'courier_name', null,
      'dispatch_attempts', 0,
      'company_partners', '[]'::jsonb
    );
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'company_name', p.company_name,
        'partner_priority', p.partner_priority,
        'status', p.status
      )
      order by p.partner_priority
    ),
    '[]'::jsonb
  )
  into v_company_partners
  from public.restaurant_external_delivery_dispatch d
  join public.organizations company
    on company.id = d.delivery_organization_id
  where d.delivery_request_id = v_delivery_request_id;

  select a.status,
         coalesce(nullif(cp.display_name, ''), nullif(profile.full_name, ''))
    into v_assignment_status, v_courier_name
  from public.platform_delivery_assignments a
  left join public.platform_courier_profiles cp
    on cp.user_id = a.courier_user_id
  left join public.profiles profile
    on profile.id = a.courier_user_id
  where a.delivery_request_id = v_delivery_request_id
    and a.status in (
      'offered','accepted','heading_to_pickup','picked_up','heading_to_customer'
    )
  order by a.updated_at desc
  limit 1;

  if v_assignment_status is null then
    select a.status, nullif(profile.full_name, '')
      into v_assignment_status, v_courier_name
    from public.delivery_courier_assignments a
    left join public.profiles profile
      on profile.id = a.courier_user_id
    where a.delivery_request_id = v_delivery_request_id
      and a.status in (
        'offered','accepted','heading_to_pickup','picked_up','heading_to_customer'
      )
    order by a.updated_at desc
    limit 1;
  end if;

  select
    (select count(*)::integer
     from public.platform_delivery_dispatch_attempts a
     where a.delivery_request_id = v_delivery_request_id)
    +
    (select count(*)::integer
     from public.delivery_dispatch_attempts a
     where a.delivery_request_id = v_delivery_request_id)
  into v_dispatch_attempts;

  if v_delivery_status = 'completed' then
    v_state := 'delivered';
  elsif v_delivery_status = 'cancelled' then
    v_state := 'cancelled';
  elsif v_assignment_status is not null then
    v_state := v_assignment_status;
  elsif exists (
    select 1
    from public.restaurant_external_delivery_dispatch d
    where d.delivery_request_id = v_delivery_request_id
      and d.status = 'accepted'
  ) then
    v_state := 'company_partner_accepted';
  elsif exists (
    select 1
    from public.restaurant_external_delivery_dispatch d
    where d.delivery_request_id = v_delivery_request_id
      and d.status = 'pending'
  ) then
    v_state := 'waiting_company_partner';
  elsif exists (
    select 1
    from public.platform_delivery_assignments a
    where a.delivery_request_id = v_delivery_request_id
      and a.status = 'declined'
  ) then
    v_state := 'declined';
  elsif exists (
    select 1
    from public.platform_delivery_assignments a
    where a.delivery_request_id = v_delivery_request_id
      and a.status = 'failed'
  ) then
    v_state := 'failed';
  else
    v_state := 'waiting_for_courier';
  end if;

  return jsonb_build_object(
    'state', v_state,
    'courier_name', v_courier_name,
    'dispatch_attempts', coalesce(v_dispatch_attempts, 0),
    'company_partners', coalesce(v_company_partners, '[]'::jsonb)
  );
end;
$function$;

revoke all on function public.get_restaurant_food_order_delivery_status(uuid)
  from public, anon;
grant execute on function public.get_restaurant_food_order_delivery_status(uuid)
  to authenticated;
