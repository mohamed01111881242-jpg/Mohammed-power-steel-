-- Read-only restaurant owner view of the one-time combined customer collection.
-- This reveals amounts and collection state only; no customer address or courier PII.

create or replace function public.maaref_restaurant_list_order_collection_status(
  p_restaurant_organization_id uuid,
  p_limit integer default 100
) returns table(
  food_order_request_id uuid,
  delivery_request_id uuid,
  collection_status text,
  food_subtotal_egp numeric(12,2),
  delivery_fee_egp numeric(12,2),
  customer_collection_total_egp numeric(12,2),
  courier_lane text,
  collected_at timestamptz
)
language plpgsql
stable
security definer
set search_path=''
as $function$
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager','cashier']) then
    raise exception 'Restaurant finance read access required' using errcode='42501';
  end if;
  if not exists(select 1 from public.organizations
    where id=p_restaurant_organization_id and account_type='restaurant') then
    raise exception 'Restaurant organization was not found';
  end if;

  return query
  select r.id,
    s.delivery_request_id,
    case when s.id is null then 'awaiting_snapshot'
         when collected.created_at is null then 'due'
         else 'cash_collected' end,
    s.food_subtotal_egp,
    s.delivery_fee_egp,
    s.customer_collection_total_egp,
    s.courier_lane,
    collected.created_at
  from public.service_requests r
  left join public.restaurant_order_financial_snapshots s
    on s.food_order_request_id=r.id
  left join lateral (
    select e.created_at
    from public.restaurant_order_collection_events e
    where e.snapshot_id=s.id and e.event_type='cash_collected'
    order by e.created_at desc
    limit 1
  ) collected on true
  where r.request_type='food_order'
    and r.targeted_provider_organization_id=p_restaurant_organization_id
  order by r.created_at desc
  limit greatest(1,least(coalesce(p_limit,100),200));
end;
$function$;

revoke all on function public.maaref_restaurant_list_order_collection_status(uuid,integer) from public,anon;
grant execute on function public.maaref_restaurant_list_order_collection_status(uuid,integer) to authenticated;

comment on function public.maaref_restaurant_list_order_collection_status(uuid,integer) is
  'Read-only restaurant-scoped combined food and delivery collection status; returns no customer addresses or courier personal data.';
