-- Immutable combined customer collection snapshot for restaurant orders delivered by
-- Maaref platform couriers or accepted restaurant delivery-company partners. It remains
-- separate from Marsool and company settlement ledgers and records gross amounts only.

create table if not exists public.restaurant_order_financial_snapshots (
  id uuid primary key default gen_random_uuid(),
  food_order_request_id uuid not null unique references public.service_requests(id) on delete restrict,
  delivery_request_id uuid not null unique references public.service_requests(id) on delete restrict,
  restaurant_organization_id uuid not null references public.organizations(id) on delete restrict,
  customer_user_id uuid not null references auth.users(id) on delete restrict,
  courier_lane text not null check(courier_lane in ('maaref_platform_courier','delivery_company')),
  platform_courier_user_id uuid references auth.users(id) on delete restrict,
  platform_assignment_id uuid references public.platform_delivery_assignments(id) on delete restrict,
  delivery_company_organization_id uuid references public.organizations(id) on delete restrict,
  delivery_company_courier_user_id uuid references auth.users(id) on delete restrict,
  delivery_company_assignment_id uuid references public.delivery_courier_assignments(id) on delete restrict,
  food_subtotal_egp numeric(12,2) not null check(food_subtotal_egp >= 0),
  delivery_fee_egp numeric(12,2) not null check(delivery_fee_egp >= 0),
  customer_collection_total_egp numeric(12,2) not null check(customer_collection_total_egp >= 0),
  currency_code text not null default 'EGP' check(currency_code='EGP'),
  calculation_snapshot jsonb not null,
  created_at timestamptz not null default now(),
  check(round(food_subtotal_egp + delivery_fee_egp,2)=round(customer_collection_total_egp,2)),
  check(
    (courier_lane='maaref_platform_courier'
      and platform_courier_user_id is not null and platform_assignment_id is not null
      and delivery_company_organization_id is null and delivery_company_courier_user_id is null
      and delivery_company_assignment_id is null)
    or
    (courier_lane='delivery_company'
      and platform_courier_user_id is null and platform_assignment_id is null
      and delivery_company_organization_id is not null and delivery_company_courier_user_id is not null
      and delivery_company_assignment_id is not null)
  )
);
create index if not exists restaurant_order_financial_snapshots_platform_courier_idx
  on public.restaurant_order_financial_snapshots(platform_courier_user_id,created_at desc)
  where platform_courier_user_id is not null;
create index if not exists restaurant_order_financial_snapshots_company_courier_idx
  on public.restaurant_order_financial_snapshots(delivery_company_courier_user_id,created_at desc)
  where delivery_company_courier_user_id is not null;

create table if not exists public.restaurant_order_collection_events (
  id uuid primary key default gen_random_uuid(),
  snapshot_id uuid not null references public.restaurant_order_financial_snapshots(id) on delete restrict,
  food_order_request_id uuid not null references public.service_requests(id) on delete restrict,
  event_type text not null check(event_type in ('collection_due','cash_collected')),
  collection_method text not null check(collection_method in ('cash','not_selected')),
  amount_egp numeric(12,2) not null check(amount_egp >= 0),
  currency_code text not null default 'EGP' check(currency_code='EGP'),
  idempotency_key text not null unique check(length(idempotency_key) between 8 and 160),
  actor_user_id uuid references auth.users(id) on delete set null,
  gateway_provider text,
  gateway_reference text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  check((event_type='collection_due' and collection_method='not_selected')
     or (event_type='cash_collected' and collection_method='cash')),
  check(gateway_provider is null and gateway_reference is null)
);
create index if not exists restaurant_order_collection_events_snapshot_idx
  on public.restaurant_order_collection_events(snapshot_id,created_at);

-- These are clearing/liability lines, not a claim that the delivery fee is net profit.
-- The direct-courier compensation policy must be approved before courier payable or
-- Maaref net-profit lines can be posted.
create table if not exists public.restaurant_order_finance_ledger (
  id uuid primary key default gen_random_uuid(),
  snapshot_id uuid not null references public.restaurant_order_financial_snapshots(id) on delete restrict,
  food_order_request_id uuid not null references public.service_requests(id) on delete restrict,
  line_type text not null check(line_type in ('restaurant_food_payable','delivery_fee_gross')),
  amount_egp numeric(12,2) not null check(amount_egp >= 0),
  currency_code text not null default 'EGP' check(currency_code='EGP'),
  source_key text not null unique,
  terms_snapshot jsonb not null,
  created_at timestamptz not null default now(),
  unique(snapshot_id,line_type)
);

alter table public.restaurant_order_financial_snapshots enable row level security;
alter table public.restaurant_order_collection_events enable row level security;
alter table public.restaurant_order_finance_ledger enable row level security;
revoke all on public.restaurant_order_financial_snapshots from public,anon,authenticated;
revoke all on public.restaurant_order_collection_events from public,anon,authenticated;
revoke all on public.restaurant_order_finance_ledger from public,anon,authenticated;

create or replace function private.reject_restaurant_order_finance_mutation()
returns trigger language plpgsql set search_path=''
as $function$
begin
  raise exception 'Restaurant order financial records are append-only';
end;
$function$;
drop trigger if exists restaurant_order_financial_snapshots_immutable
  on public.restaurant_order_financial_snapshots;
create trigger restaurant_order_financial_snapshots_immutable
  before update or delete on public.restaurant_order_financial_snapshots
  for each row execute function private.reject_restaurant_order_finance_mutation();
drop trigger if exists restaurant_order_collection_events_immutable
  on public.restaurant_order_collection_events;
create trigger restaurant_order_collection_events_immutable
  before update or delete on public.restaurant_order_collection_events
  for each row execute function private.reject_restaurant_order_finance_mutation();
drop trigger if exists restaurant_order_finance_ledger_immutable
  on public.restaurant_order_finance_ledger;
create trigger restaurant_order_finance_ledger_immutable
  before update or delete on public.restaurant_order_finance_ledger
  for each row execute function private.reject_restaurant_order_finance_mutation();

create or replace function public.maaref_create_restaurant_order_financial_snapshot(
  p_food_order_request_id uuid
) returns jsonb
language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_food public.service_requests%rowtype;
  v_delivery public.service_requests%rowtype;
  v_platform_assignment public.platform_delivery_assignments%rowtype;
  v_company_assignment public.delivery_courier_assignments%rowtype;
  v_courier_lane text;
  v_platform_courier_user_id uuid;
  v_platform_assignment_id uuid;
  v_delivery_company_organization_id uuid;
  v_delivery_company_courier_user_id uuid;
  v_delivery_company_assignment_id uuid;
  v_food_total numeric(12,2);
  v_delivery_fee numeric(12,2);
  v_snapshot public.restaurant_order_financial_snapshots%rowtype;
  v_calc jsonb;
begin
  if v_actor is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if p_food_order_request_id is null then raise exception 'Food order id is required'; end if;

  select * into v_food from public.service_requests
   where id=p_food_order_request_id and request_type='food_order' for share;
  if not found or v_food.targeted_provider_organization_id is null then
    raise exception 'Restaurant food order was not found';
  end if;
  if not exists(select 1 from public.organizations
    where id=v_food.targeted_provider_organization_id and account_type='restaurant') then
    raise exception 'Food order target is not a restaurant';
  end if;

  select * into v_delivery from public.service_requests
   where parent_request_id=v_food.id and request_type='delivery' for share;
  if not found then raise exception 'Linked restaurant delivery request is not ready'; end if;

  -- Resolve exactly one completed restaurant delivery lane. Company partner
  -- rows must match the accepted restaurant dispatch record; Marsool stays separate.
  select * into v_platform_assignment from public.platform_delivery_assignments
   where delivery_request_id=v_delivery.id and status='delivered'
   for share;
  if found then
    if v_platform_assignment.courier_user_id is distinct from v_actor then
      raise exception 'Only the assigned Maaref platform courier may snapshot this order'
        using errcode='42501';
    end if;
    if exists(select 1 from public.delivery_courier_assignments
        where delivery_request_id=v_delivery.id and status='delivered') then
      raise exception 'Conflicting completed courier lanes exist for this delivery';
    end if;
    v_courier_lane:='maaref_platform_courier';
    v_platform_courier_user_id:=v_platform_assignment.courier_user_id;
    v_platform_assignment_id:=v_platform_assignment.id;
  else
    select a.* into v_company_assignment
      from public.delivery_courier_assignments a
      join public.restaurant_external_delivery_dispatch d
        on d.delivery_request_id=a.delivery_request_id
       and d.delivery_organization_id=a.provider_organization_id
       and d.status='accepted'
     where a.delivery_request_id=v_delivery.id and a.status='delivered'
     for share of a;
    if not found or v_company_assignment.courier_user_id is distinct from v_actor then
      raise exception 'Only the assigned completed restaurant delivery courier may snapshot this order'
        using errcode='42501';
    end if;
    v_courier_lane:='delivery_company';
    v_delivery_company_organization_id:=v_company_assignment.provider_organization_id;
    v_delivery_company_courier_user_id:=v_company_assignment.courier_user_id;
    v_delivery_company_assignment_id:=v_company_assignment.id;
  end if;
  if exists(select 1 from public.marsool_delivery_requests where id=v_delivery.id) then
    raise exception 'Marsool deliveries cannot use restaurant collection accounting';
  end if;

  select coalesce(sum(line_total_egp),0)::numeric(12,2)
    into v_food_total
    from public.restaurant_order_items
   where request_id=v_food.id
     and restaurant_organization_id=v_food.targeted_provider_organization_id;
  if not exists(select 1 from public.restaurant_order_items where request_id=v_food.id)
     or v_food_total<0 then
    raise exception 'Authoritative restaurant item snapshot is missing';
  end if;

  select coalesce(v_delivery.delivery_fee_egp,(
    select o.price from public.offers o
    where o.request_id=v_delivery.id and o.status='accepted'
      and (v_courier_lane<>'delivery_company'
        or o.provider_organization_id=v_delivery_company_organization_id)
    order by o.updated_at desc limit 1
  )) into v_delivery_fee;
  if v_delivery_fee is null or v_delivery_fee<0 then
    raise exception 'An accepted delivery fee is required before collection';
  end if;

  v_calc:=jsonb_build_object(
    'source','restaurant_order_items_and_explicit_delivery_fee',
    'food_order_request_id',v_food.id,
    'delivery_request_id',v_delivery.id,
    'restaurant_organization_id',v_food.targeted_provider_organization_id,
    'customer_user_id',v_food.created_by,
    'courier_lane',v_courier_lane,
    'platform_assignment_id',v_platform_assignment_id,
    'platform_courier_user_id',v_platform_courier_user_id,
    'delivery_company_organization_id',v_delivery_company_organization_id,
    'delivery_company_assignment_id',v_delivery_company_assignment_id,
    'delivery_company_courier_user_id',v_delivery_company_courier_user_id,
    'food_subtotal_egp',v_food_total,
    'delivery_fee_egp',v_delivery_fee,
    'customer_collection_total_egp',round(v_food_total+v_delivery_fee,2),
    'currency_code','EGP',
    'collection_convention','single_customer_collection_food_plus_delivery',
    'marsool_lane_included',false,
    'delivery_company_lane_included',v_courier_lane='delivery_company'
  );

  insert into public.restaurant_order_financial_snapshots(
    food_order_request_id,delivery_request_id,restaurant_organization_id,
    customer_user_id,courier_lane,platform_courier_user_id,platform_assignment_id,
    delivery_company_organization_id,delivery_company_courier_user_id,delivery_company_assignment_id,
    food_subtotal_egp,delivery_fee_egp,customer_collection_total_egp,
    currency_code,calculation_snapshot
  ) values(
    v_food.id,v_delivery.id,v_food.targeted_provider_organization_id,
    v_food.created_by,v_courier_lane,v_platform_courier_user_id,v_platform_assignment_id,
    v_delivery_company_organization_id,v_delivery_company_courier_user_id,v_delivery_company_assignment_id,
    v_food_total,v_delivery_fee,round(v_food_total+v_delivery_fee,2),
    'EGP',v_calc
  ) on conflict(food_order_request_id) do nothing;

  select * into v_snapshot from public.restaurant_order_financial_snapshots
   where food_order_request_id=v_food.id for share;
  if v_snapshot.delivery_request_id is distinct from v_delivery.id
     or v_snapshot.restaurant_organization_id is distinct from v_food.targeted_provider_organization_id
     or v_snapshot.customer_user_id is distinct from v_food.created_by
     or v_snapshot.courier_lane is distinct from v_courier_lane
     or v_snapshot.platform_courier_user_id is distinct from v_platform_courier_user_id
     or v_snapshot.platform_assignment_id is distinct from v_platform_assignment_id
     or v_snapshot.delivery_company_organization_id is distinct from v_delivery_company_organization_id
     or v_snapshot.delivery_company_courier_user_id is distinct from v_delivery_company_courier_user_id
     or v_snapshot.delivery_company_assignment_id is distinct from v_delivery_company_assignment_id
     or v_snapshot.food_subtotal_egp is distinct from v_food_total
     or v_snapshot.delivery_fee_egp is distinct from v_delivery_fee
     or v_snapshot.customer_collection_total_egp is distinct from round(v_food_total+v_delivery_fee,2) then
    raise exception 'Existing immutable financial snapshot conflicts with current order data';
  end if;

  insert into public.restaurant_order_collection_events(
    snapshot_id,food_order_request_id,event_type,collection_method,
    amount_egp,idempotency_key,actor_user_id,metadata
  ) values(
    v_snapshot.id,v_food.id,'collection_due','not_selected',
    v_snapshot.customer_collection_total_egp,
    'restaurant-order-collection-due:'||v_food.id::text,
    v_actor,jsonb_build_object('food_subtotal_egp',v_food_total,'delivery_fee_egp',v_delivery_fee)
  ) on conflict(idempotency_key) do nothing;

  insert into public.restaurant_order_finance_ledger(
    snapshot_id,food_order_request_id,line_type,amount_egp,source_key,terms_snapshot
  ) values
   (v_snapshot.id,v_food.id,'restaurant_food_payable',v_food_total,
    'restaurant-order-food-payable:'||v_food.id::text,
    jsonb_build_object('basis','restaurant_order_items','amount_egp',v_food_total,'currency_code','EGP')),
   (v_snapshot.id,v_food.id,'delivery_fee_gross',v_delivery_fee,
    'restaurant-order-delivery-fee-gross:'||v_food.id::text,
    jsonb_build_object('basis','accepted_delivery_fee','amount_egp',v_delivery_fee,'currency_code','EGP'))
  on conflict(source_key) do nothing;

  return jsonb_build_object(
    'snapshot_id',v_snapshot.id,'food_order_request_id',v_food.id,
    'delivery_request_id',v_delivery.id,'food_subtotal_egp',v_snapshot.food_subtotal_egp,
    'delivery_fee_egp',v_snapshot.delivery_fee_egp,
    'customer_collection_total_egp',v_snapshot.customer_collection_total_egp,
    'currency_code',v_snapshot.currency_code,'collection_status',case when exists(select 1 from public.restaurant_order_collection_events e where e.snapshot_id=v_snapshot.id and e.event_type='cash_collected') then 'cash_collected' else 'due' end,
    'collection_method',case when exists(select 1 from public.restaurant_order_collection_events e where e.snapshot_id=v_snapshot.id and e.event_type='cash_collected') then 'cash' else 'not_selected' end,
    'replayed',v_snapshot.created_at<now()-interval '1 second'
  );
end;
$function$;

create or replace function public.maaref_record_restaurant_order_cash_collection(
  p_snapshot_id uuid,
  p_idempotency_key text
) returns jsonb
language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_snapshot public.restaurant_order_financial_snapshots%rowtype;
  v_event public.restaurant_order_collection_events%rowtype;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_snapshot_id is null or p_idempotency_key is null
     or length(p_idempotency_key) not between 8 and 160 then
    raise exception 'Snapshot id and valid idempotency key are required';
  end if;

  select * into v_snapshot from public.restaurant_order_financial_snapshots
   where id=p_snapshot_id for update;
  if not found then raise exception 'Collection snapshot was not found'; end if;
  if v_snapshot.courier_lane='maaref_platform_courier' then
    if v_snapshot.platform_courier_user_id is distinct from v_actor
       or not exists(select 1 from public.platform_delivery_assignments
         where id=v_snapshot.platform_assignment_id
           and delivery_request_id=v_snapshot.delivery_request_id
           and courier_user_id=v_actor and status='delivered') then
      raise exception 'Only the assigned completed Maaref platform courier may record collection'
        using errcode='42501';
    end if;
  elsif v_snapshot.courier_lane='delivery_company' then
    if v_snapshot.delivery_company_courier_user_id is distinct from v_actor
       or not exists(select 1 from public.delivery_courier_assignments
         where id=v_snapshot.delivery_company_assignment_id
           and delivery_request_id=v_snapshot.delivery_request_id
           and provider_organization_id=v_snapshot.delivery_company_organization_id
           and courier_user_id=v_actor and status='delivered')
       or not exists(select 1 from public.restaurant_external_delivery_dispatch
         where delivery_request_id=v_snapshot.delivery_request_id
           and delivery_organization_id=v_snapshot.delivery_company_organization_id
           and status='accepted') then
      raise exception 'Only the assigned completed restaurant partner courier may record collection'
        using errcode='42501';
    end if;
  else
    raise exception 'Unsupported restaurant courier lane';
  end if;
  if exists(select 1 from public.restaurant_order_collection_events
    where snapshot_id=v_snapshot.id and event_type='cash_collected') then
    select * into v_event from public.restaurant_order_collection_events
     where snapshot_id=v_snapshot.id and event_type='cash_collected' limit 1;
    if v_event.idempotency_key<>p_idempotency_key then
      raise exception 'Customer collection was already recorded with another key';
    end if;
    return jsonb_build_object('event_id',v_event.id,'snapshot_id',v_snapshot.id,
      'amount_egp',v_event.amount_egp,'status','cash_collected','replayed',true);
  end if;

  insert into public.restaurant_order_collection_events(
    snapshot_id,food_order_request_id,event_type,collection_method,amount_egp,
    idempotency_key,actor_user_id,metadata
  ) values(
    v_snapshot.id,v_snapshot.food_order_request_id,'cash_collected','cash',
    v_snapshot.customer_collection_total_egp,p_idempotency_key,v_actor,
    jsonb_build_object('collection_convention','food_plus_delivery_single_collection',
      'food_subtotal_egp',v_snapshot.food_subtotal_egp,
      'delivery_fee_egp',v_snapshot.delivery_fee_egp,
      'customer_collection_total_egp',v_snapshot.customer_collection_total_egp)
  ) returning * into v_event;

  return jsonb_build_object('event_id',v_event.id,'snapshot_id',v_snapshot.id,
    'amount_egp',v_event.amount_egp,'status','cash_collected','replayed',false);
end;
$function$;


create or replace function public.maaref_create_restaurant_delivery_collection_snapshot(
  p_delivery_request_id uuid
) returns jsonb
language plpgsql security definer set search_path=''
as $function$
declare
  v_food_order_request_id uuid;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if p_delivery_request_id is null then raise exception 'Delivery request id is required'; end if;
  select parent_request_id into v_food_order_request_id
    from public.service_requests
   where id=p_delivery_request_id and request_type='delivery'
   for share;
  if not found or v_food_order_request_id is null
     or not exists(select 1 from public.service_requests
       where id=v_food_order_request_id and request_type='food_order') then
    raise exception 'This delivery is not linked to a restaurant food order';
  end if;
  return public.maaref_create_restaurant_order_financial_snapshot(v_food_order_request_id);
end;
$function$;

revoke all on function public.maaref_create_restaurant_order_financial_snapshot(uuid) from public,anon;
revoke all on function public.maaref_create_restaurant_delivery_collection_snapshot(uuid) from public,anon;
revoke all on function public.maaref_record_restaurant_order_cash_collection(uuid,text) from public,anon;
grant execute on function public.maaref_create_restaurant_order_financial_snapshot(uuid) to authenticated;
grant execute on function public.maaref_create_restaurant_delivery_collection_snapshot(uuid) to authenticated;
grant execute on function public.maaref_record_restaurant_order_cash_collection(uuid,text) to authenticated;

comment on table public.restaurant_order_financial_snapshots is
  'Immutable combined food plus delivery collection snapshot for Maaref platform-courier restaurant deliveries only; excludes delivery-company and Marsool lanes.';
comment on table public.restaurant_order_finance_ledger is
  'Append-only restaurant food payable and gross delivery-fee clearing lines. Does not infer platform net profit or courier pay without an approved platform-courier compensation policy.';
