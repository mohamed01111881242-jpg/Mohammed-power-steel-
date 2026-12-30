-- DRAFT ONLY: review and test on an isolated Supabase branch before applying.
-- This file is intentionally not deployed to the connected production project.
-- Provides minimal progress for customer-owned delivery requests without courier PII.

create or replace function public.list_customer_delivery_progress(p_request_ids uuid[])
returns table (
  request_id uuid,
  request_status text,
  delivery_request_id uuid,
  delivery_status text,
  assignment_source text,
  delivery_state text,
  assignment_conflict boolean,
  updated_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null then
    raise exception 'Sign in is required' using errcode = '42501';
  end if;

  if coalesce(cardinality(p_request_ids), 0) > 100 then
    raise exception 'A maximum of 100 request IDs is allowed';
  end if;

  return query
  with owned_requests as (
    select r.id, r.status, r.request_type, r.updated_at
    from public.service_requests r
    where r.id = any(coalesce(p_request_ids, '{}'::uuid[]))
      and r.created_by = (select auth.uid())
      and r.request_type in ('delivery', 'food_order')
  ),
  delivery_rows as (
    select o.id as parent_id, o.status as parent_status, o.updated_at as parent_updated_at,
      d.id as delivery_id, d.status as delivery_status, d.updated_at as delivery_updated_at
    from owned_requests o
    left join lateral (
      select x.id, x.status, x.updated_at
      from public.service_requests x
      where x.request_type = 'delivery'
        and (x.id = o.id or x.parent_request_id = o.id)
      order by x.created_at desc
      limit 1
    ) d on true
  ),
  assignment_rows as (
    select d.*,
      coalesce(pa.status, ca.status) as assignment_status,
      case when pa.id is not null and ca.id is not null then 'platform+company'
           when pa.id is not null then 'platform'
           when ca.id is not null then 'company'
           else null end as source,
      pa.id as platform_assignment_id,
      ca.id as company_assignment_id,
      greatest(
        coalesce(d.delivery_updated_at, '-infinity'::timestamptz),
        coalesce(pa.updated_at, '-infinity'::timestamptz),
        coalesce(ca.updated_at, '-infinity'::timestamptz)
      ) as last_update
    from delivery_rows d
    left join lateral (
      select a.id, a.status, a.updated_at
      from public.platform_delivery_assignments a
      where a.delivery_request_id = d.delivery_id
      order by
        case when a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer') then 0 else 1 end,
        a.updated_at desc
      limit 1
    ) pa on true
    left join lateral (
      select a.id, a.status, a.updated_at
      from public.delivery_courier_assignments a
      where a.delivery_request_id = d.delivery_id
      order by
        case when a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer') then 0 else 1 end,
        a.updated_at desc
      limit 1
    ) ca on true
  )
  select
    a.parent_id,
    a.parent_status,
    a.delivery_id,
    a.delivery_status,
    a.source,
    case
      when a.source = 'platform+company' then 'assignment_conflict'
      when a.parent_status = 'cancelled' or a.delivery_status = 'cancelled' then 'cancelled'
      when a.parent_status = 'completed' or a.delivery_status = 'completed' then 'delivered'
      when a.assignment_status = 'delivered' then 'delivered'
      when a.assignment_status = 'failed' or a.assignment_status = 'declined' then 'needs_reassignment'
      when a.assignment_status is not null then a.assignment_status
      when a.delivery_id is null then 'not_created'
      else 'waiting_for_courier'
    end,
    (a.platform_assignment_id is not null and a.company_assignment_id is not null),
    greatest(a.parent_updated_at, coalesce(a.last_update, a.parent_updated_at))
  from assignment_rows a;
end;
$function$;

revoke all on function public.list_customer_delivery_progress(uuid[]) from public;
revoke all on function public.list_customer_delivery_progress(uuid[]) from anon;
grant execute on function public.list_customer_delivery_progress(uuid[]) to authenticated;
