-- Customer-safe delivery progress for food orders.
-- Exposes only status and courier display name for requests owned by auth.uid().
create or replace function private.list_customer_food_order_delivery_progress_impl(p_request_ids uuid[])
returns table(
  request_id uuid,
  restaurant_organization_id uuid,
  restaurant_name text,
  restaurant_status text,
  prep_minutes integer,
  kitchen_updated_at timestamptz,
  delivery_state text,
  courier_name text,
  delivery_updated_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $function$
  with owned_food_orders as (
    select r.id, r.targeted_provider_organization_id
    from public.service_requests r
    where r.id = any(coalesce(p_request_ids, '{}'::uuid[]))
      and r.request_type = 'food_order'
      and r.created_by = (select auth.uid())
      and coalesce(cardinality(p_request_ids), 0) <= 100
  )
  select f.id, o.id, o.name,
    coalesce(op.status, 'confirmed'),
    coalesce(op.prep_minutes, 20), op.updated_at,
    case
      when d.id is null then 'not_created'
      when d.status = 'completed' then 'delivered'
      when d.status = 'cancelled' then 'cancelled'
      when pa.status is not null then pa.status
      when ca.status is not null then ca.status
      when exists (select 1 from public.restaurant_external_delivery_dispatch x
        where x.delivery_request_id = d.id and x.status = 'accepted') then 'company_partner_accepted'
      when exists (select 1 from public.restaurant_external_delivery_dispatch x
        where x.delivery_request_id = d.id and x.status = 'pending') then 'waiting_company_partner'
      else 'waiting_for_courier'
    end,
    coalesce(pa.display_name, pa.full_name, ca.display_name, ca.full_name),
    greatest(
      coalesce(d.updated_at, '-infinity'::timestamptz),
      coalesce(pa.assignment_updated_at, '-infinity'::timestamptz),
      coalesce(ca.assignment_updated_at, '-infinity'::timestamptz),
      coalesce(op.updated_at, '-infinity'::timestamptz)
    )
  from owned_food_orders f
  join public.organizations o on o.id = f.targeted_provider_organization_id
    and o.account_type = 'restaurant'
  join public.offers a on a.request_id = f.id
    and a.provider_organization_id = o.id and a.status = 'accepted'
  left join public.restaurant_order_operations op
    on op.request_id = f.id and op.restaurant_organization_id = o.id
  left join lateral (
    select d0.id, d0.status, d0.updated_at
    from public.service_requests d0
    where d0.parent_request_id = f.id and d0.request_type = 'delivery'
    order by d0.created_at desc limit 1
  ) d on true
  left join lateral (
    select a0.status, a0.updated_at as assignment_updated_at,
      cp.display_name, pr.full_name
    from public.platform_delivery_assignments a0
    left join public.platform_courier_profiles cp on cp.user_id = a0.courier_user_id
    left join public.profiles pr on pr.id = a0.courier_user_id
    where a0.delivery_request_id = d.id
    order by case when a0.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer') then 0 else 1 end,
      a0.updated_at desc limit 1
  ) pa on true
  left join lateral (
    select a0.status, a0.updated_at as assignment_updated_at,
      cp.display_name, pr.full_name
    from public.delivery_courier_assignments a0
    left join public.delivery_courier_profiles cp
      on cp.organization_id = a0.provider_organization_id and cp.courier_user_id = a0.courier_user_id
    left join public.profiles pr on pr.id = a0.courier_user_id
    where a0.delivery_request_id = d.id
    order by case when a0.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer') then 0 else 1 end,
      a0.updated_at desc limit 1
  ) ca on true;
$function$;

revoke execute on function private.list_customer_food_order_delivery_progress_impl(uuid[]) from public, anon;
grant execute on function private.list_customer_food_order_delivery_progress_impl(uuid[]) to authenticated;

create or replace function public.list_customer_food_order_delivery_progress(p_request_ids uuid[])
returns table(request_id uuid, restaurant_organization_id uuid, restaurant_name text, restaurant_status text, prep_minutes integer, kitchen_updated_at timestamptz, delivery_state text, courier_name text, delivery_updated_at timestamptz)
language sql stable security invoker set search_path = ''
as $wrapper$
  select * from private.list_customer_food_order_delivery_progress_impl(p_request_ids);
$wrapper$;

revoke execute on function public.list_customer_food_order_delivery_progress(uuid[]) from public, anon;
grant execute on function public.list_customer_food_order_delivery_progress(uuid[]) to authenticated;
