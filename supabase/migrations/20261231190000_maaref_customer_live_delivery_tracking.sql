-- Customer live delivery tracking contract.
-- Location is exposed only to the authenticated owner of the food order,
-- only after a courier accepts the task, and only while the position is fresh.
-- This migration is feature-branch only until staging/RLS integration tests pass.

begin;

create or replace function private.list_customer_food_order_delivery_progress_v2(p_request_ids uuid[])
returns table (
  request_id uuid,
  restaurant_organization_id uuid,
  restaurant_name text,
  restaurant_status text,
  prep_minutes integer,
  kitchen_updated_at timestamptz,
  delivery_state text,
  courier_name text,
  delivery_updated_at timestamptz,
  courier_source text,
  courier_latitude double precision,
  courier_longitude double precision,
  courier_location_updated_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if coalesce(cardinality(p_request_ids), 0) > 100 then
    raise exception 'Too many request IDs';
  end if;

  return query
  with owned_food_orders as (
    select r.id, r.targeted_provider_organization_id
    from public.service_requests r
    where r.id = any(coalesce(p_request_ids, '{}'::uuid[]))
      and r.request_type = 'food_order'
      and r.created_by = (select auth.uid())
  )
  select
    f.id,
    o.id,
    o.name,
    coalesce(op.status, 'pending'),
    coalesce(op.prep_minutes, 20),
    op.stage_started_at,
    case
      when d.id is null then 'not_created'
      when d.status = 'completed' then 'delivered'
      when d.status = 'cancelled' then 'cancelled'
      when d.delivery_fee_egp is null then 'awaiting_customer_quote'
      when a.assignment_status is not null then a.assignment_status
      when exists (
        select 1 from public.restaurant_external_delivery_dispatch x
        where x.delivery_request_id = d.id and x.status = 'accepted'
      ) then 'company_partner_accepted'
      when exists (
        select 1 from public.restaurant_external_delivery_dispatch x
        where x.delivery_request_id = d.id and x.status = 'pending'
      ) then 'waiting_company_partner'
      else 'waiting_for_courier'
    end,
    case
      when a.assignment_source = 'platform' then coalesce(pcp.display_name, pprof.full_name)
      when a.assignment_source = 'company' then coalesce(dcp.display_name, dprof.full_name)
      else null
    end,
    greatest(
      coalesce(d.updated_at, '-infinity'::timestamptz),
      coalesce(a.assignment_updated_at, '-infinity'::timestamptz),
      coalesce(op.stage_started_at, '-infinity'::timestamptz)
    ),
    case
      when a.assignment_status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
        then a.assignment_source
      else null
    end,
    case
      when a.assignment_status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
       and d.status not in ('completed','cancelled')
       and coalesce(pcpres.last_seen_at, dcpres.last_seen_at) > now() - interval '2 minutes'
       and coalesce(pcpres.last_seen_at, dcpres.last_seen_at) <= now()
       and coalesce(pcpres.current_latitude, dcpres.current_latitude) between -90 and 90
       and coalesce(pcpres.current_longitude, dcpres.current_longitude) between -180 and 180
        then coalesce(pcpres.current_latitude, dcpres.current_latitude)
      else null
    end,
    case
      when a.assignment_status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
       and d.status not in ('completed','cancelled')
       and coalesce(pcpres.last_seen_at, dcpres.last_seen_at) > now() - interval '2 minutes'
       and coalesce(pcpres.last_seen_at, dcpres.last_seen_at) <= now()
       and coalesce(pcpres.current_latitude, dcpres.current_latitude) between -90 and 90
       and coalesce(pcpres.current_longitude, dcpres.current_longitude) between -180 and 180
        then coalesce(pcpres.current_longitude, dcpres.current_longitude)
      else null
    end,
    case
      when a.assignment_status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
       and d.status not in ('completed','cancelled')
       and coalesce(pcpres.last_seen_at, dcpres.last_seen_at) > now() - interval '2 minutes'
       and coalesce(pcpres.last_seen_at, dcpres.last_seen_at) <= now()
       and coalesce(pcpres.current_latitude, dcpres.current_latitude) between -90 and 90
       and coalesce(pcpres.current_longitude, dcpres.current_longitude) between -180 and 180
        then coalesce(pcpres.last_seen_at, dcpres.last_seen_at)
      else null
    end
  from owned_food_orders f
  join public.organizations o
    on o.id = f.targeted_provider_organization_id
   and o.account_type = 'restaurant'
  left join public.restaurant_order_operations op
    on op.request_id = f.id and op.restaurant_organization_id = o.id
  left join lateral (
    select d0.id, d0.status, d0.updated_at, d0.delivery_fee_egp
    from public.service_requests d0
    where d0.parent_request_id = f.id and d0.request_type = 'delivery'
    order by d0.created_at desc
    limit 1
  ) d on true
  left join lateral (
    select x.assignment_source, x.assignment_status, x.courier_user_id, x.provider_organization_id, x.assignment_updated_at
    from (
      select
        'platform'::text as assignment_source,
        a0.status as assignment_status,
        a0.courier_user_id,
        null::uuid as provider_organization_id,
        a0.updated_at as assignment_updated_at
      from public.platform_delivery_assignments a0
      where a0.delivery_request_id = d.id
      union all
      select
        'company'::text,
        a0.status,
        a0.courier_user_id,
        a0.provider_organization_id,
        a0.updated_at
      from public.delivery_courier_assignments a0
      where a0.delivery_request_id = d.id
    ) x
    order by
      case when x.assignment_status in ('accepted','heading_to_pickup','picked_up','heading_to_customer') then 0
           when x.assignment_status = 'offered' then 1
           else 2 end,
      x.assignment_updated_at desc
    limit 1
  ) a on true
  left join public.platform_courier_profiles pcp
    on a.assignment_source = 'platform' and pcp.user_id = a.courier_user_id
  left join public.profiles pprof
    on a.assignment_source = 'platform' and pprof.id = a.courier_user_id
  left join public.delivery_courier_profiles dcp
    on a.assignment_source = 'company'
   and dcp.organization_id = a.provider_organization_id
   and dcp.courier_user_id = a.courier_user_id
  left join public.profiles dprof
    on a.assignment_source = 'company' and dprof.id = a.courier_user_id
  left join public.platform_courier_presence pcpres
    on a.assignment_source = 'platform' and pcpres.user_id = a.courier_user_id
  left join public.delivery_courier_presence dcpres
    on a.assignment_source = 'company'
   and dcpres.organization_id = a.provider_organization_id
   and dcpres.user_id = a.courier_user_id;
end;
$function$;

revoke all on function private.list_customer_food_order_delivery_progress_v2(uuid[]) from public, anon, authenticated;

create or replace function public.list_customer_food_order_delivery_progress_v2(p_request_ids uuid[])
returns table (
  request_id uuid,
  restaurant_organization_id uuid,
  restaurant_name text,
  restaurant_status text,
  prep_minutes integer,
  kitchen_updated_at timestamptz,
  delivery_state text,
  courier_name text,
  delivery_updated_at timestamptz,
  courier_source text,
  courier_latitude double precision,
  courier_longitude double precision,
  courier_location_updated_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $function$
  select * from private.list_customer_food_order_delivery_progress_v2(p_request_ids);
$function$;

revoke all on function public.list_customer_food_order_delivery_progress_v2(uuid[]) from public, anon;
grant execute on function public.list_customer_food_order_delivery_progress_v2(uuid[]) to authenticated;

commit;
