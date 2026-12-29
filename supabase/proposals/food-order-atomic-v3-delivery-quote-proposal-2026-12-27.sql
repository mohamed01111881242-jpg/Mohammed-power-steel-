-- PROPOSAL ONLY. Apply after food-order-v2, organization pricing policy,
-- and restaurant quote snapshot proposals on disposable PostgreSQL.
-- This forward-only candidate binds one trusted road quote to one atomic food order.

create table if not exists public.restaurant_order_delivery_fee_snapshots (
  request_id uuid primary key references public.service_requests(id) on delete cascade,
  quote_id uuid not null unique references public.restaurant_delivery_quotes(id) on delete restrict,
  customer_user_id uuid not null references auth.users(id) on delete restrict,
  restaurant_organization_id uuid not null references public.organizations(id) on delete restrict,
  route_distance_meters bigint not null check (route_distance_meters > 0),
  route_duration_seconds integer not null check (route_duration_seconds >= 0),
  route_provider text not null check (char_length(route_provider) between 1 and 80),
  route_version text not null check (char_length(route_version) between 1 and 80),
  pickup_location_version integer not null check (pickup_location_version > 0),
  policy_version integer not null check (policy_version > 0),
  delivery_fee_piasters integer not null check (delivery_fee_piasters between 0 and 100000000),
  currency text not null default 'EGP' check (currency='EGP'),
  quoted_at timestamptz not null,
  quote_expires_at timestamptz not null,
  created_at timestamptz not null default now()
);

create table if not exists public.restaurant_order_payment_snapshots (
  request_id uuid primary key references public.service_requests(id) on delete cascade,
  payment_method text not null check (payment_method in ('cash_on_delivery','online')),
  food_subtotal_piasters bigint not null check (food_subtotal_piasters >= 0),
  delivery_fee_piasters bigint not null check (delivery_fee_piasters >= 0),
  product_unit_count bigint not null check (product_unit_count >= 0),
  product_unit_fee_piasters bigint not null check (product_unit_fee_piasters >= 0),
  expected_customer_amount_piasters bigint not null check (expected_customer_amount_piasters >= 0),
  currency text not null default 'EGP' check (currency='EGP'),
  created_at timestamptz not null default now(),
  check (expected_customer_amount_piasters =
    food_subtotal_piasters + delivery_fee_piasters + product_unit_fee_piasters)
);

alter table public.restaurant_order_payment_snapshots enable row level security;
revoke all on public.restaurant_order_payment_snapshots from public,anon,authenticated;
grant select on public.restaurant_order_payment_snapshots to service_role;

create or replace function private.prevent_restaurant_order_payment_snapshot_mutation()
returns trigger
language plpgsql
set search_path=''
as $function$
begin
  raise exception 'Restaurant order payment snapshots are immutable';
end
$function$;

revoke all on function private.prevent_restaurant_order_payment_snapshot_mutation() from public,anon,authenticated;
drop trigger if exists trg_prevent_restaurant_order_payment_snapshot_mutation
  on public.restaurant_order_payment_snapshots;
create trigger trg_prevent_restaurant_order_payment_snapshot_mutation
before update or delete on public.restaurant_order_payment_snapshots
for each row execute function private.prevent_restaurant_order_payment_snapshot_mutation();

alter table public.restaurant_order_delivery_fee_snapshots enable row level security;
revoke all on public.restaurant_order_delivery_fee_snapshots from public,anon,authenticated;
grant select on public.restaurant_order_delivery_fee_snapshots to service_role;

create or replace function public.create_food_order_atomic_v3(
  p_idempotency_key uuid,
  p_delivery_quote_id uuid,
  p_customer_organization_id uuid,
  p_restaurant_organization_id uuid,
  p_contact_name text,
  p_contact_phone text,
  p_dropoff_address text,
  p_dropoff_latitude double precision,
  p_dropoff_longitude double precision,
  p_dropoff_city text,
  p_items jsonb,
  p_order_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_payload jsonb;
  v_payload_hash bytea;
  v_existing_hash bytea;
  v_existing_request uuid;
  v_request_id uuid := pg_catalog.gen_random_uuid();
  v_restaurant public.organizations%rowtype;
  v_customer public.organizations%rowtype;
  v_item jsonb;
  v_menu public.restaurant_menu_items%rowtype;
  v_item_id uuid;
  v_quantity integer;
  v_variant_name text;
  v_unit_price numeric(12,2);
  v_extras numeric(12,2);
  v_line_total numeric(12,2);
  v_selected_addons jsonb;
  v_addon_name text;
  v_addon_price numeric(12,2);
  v_addon_snapshot jsonb;
  v_details text := '';
  v_total numeric(12,2) := 0;
  v_item_count integer := 0;
  v_bad_count integer;
  v_match_count integer;
  v_order_lines jsonb := '[]'::jsonb;
  v_line jsonb;
  v_quote public.restaurant_delivery_quotes%rowtype;
  v_pickup public.restaurant_delivery_pickup_locations%rowtype;
  v_policy public.organization_delivery_pricing_policies%rowtype;
  v_quote_rows integer := 0;
  v_product_unit_count bigint := 0;
  v_food_subtotal_piasters bigint := 0;
  v_product_unit_fee_piasters bigint := 0;
  v_expected_customer_amount_piasters bigint := 0;
begin
  if v_actor is null then
    raise exception 'Sign in is required' using errcode='42501';
  end if;
  if p_idempotency_key is null then
    raise exception 'An idempotency key is required' using errcode='22023';
  end if;
  if p_customer_organization_id is null or p_restaurant_organization_id is null then
    raise exception 'Customer and restaurant are required' using errcode='22023';
  end if;
  if p_items is null or jsonb_typeof(p_items)<>'array'
     or jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>30 then
    raise exception 'The cart must contain between 1 and 30 items' using errcode='22023';
  end if;
  if nullif(btrim(p_contact_name),'') is null
     or length(btrim(p_contact_name)) not between 2 and 120
     or length(regexp_replace(coalesce(p_contact_phone,''),'[^0-9]','','g')) not between 8 and 15
     or nullif(btrim(p_dropoff_address),'') is null
     or length(btrim(p_dropoff_address)) not between 5 and 500
     or nullif(btrim(p_dropoff_city),'') is null
     or p_dropoff_latitude is null or p_dropoff_latitude not between -90 and 90
     or p_dropoff_longitude is null or p_dropoff_longitude not between -180 and 180 then
    raise exception 'Complete and valid contact and delivery details are required' using errcode='22023';
  end if;
  if length(coalesce(p_order_note,''))>1000 then
    raise exception 'Order note is too long' using errcode='22023';
  end if;

  -- Hash all business inputs. JSONB canonicalizes object-key ordering.
  v_payload := jsonb_build_object(
    'delivery_quote_id',p_delivery_quote_id,
    'customer_organization_id',p_customer_organization_id,
    'restaurant_organization_id',p_restaurant_organization_id,
    'contact_name',btrim(p_contact_name),
    'contact_phone',btrim(p_contact_phone),
    'dropoff_address',btrim(p_dropoff_address),
    'dropoff_latitude',p_dropoff_latitude,
    'dropoff_longitude',p_dropoff_longitude,
    'dropoff_city',btrim(p_dropoff_city),
    'items',p_items,
    'order_note',coalesce(p_order_note,'')
  );
  v_payload_hash := extensions.digest(convert_to(v_payload::text,'UTF8'),'sha256');

  insert into private.food_order_mutation_requests(actor_user_id,idempotency_key,payload_hash)
  values(v_actor,p_idempotency_key,v_payload_hash)
  on conflict(actor_user_id,idempotency_key) do nothing;

  select payload_hash,food_order_request_id
    into v_existing_hash,v_existing_request
  from private.food_order_mutation_requests
  where actor_user_id=v_actor and idempotency_key=p_idempotency_key
  for update;

  if v_existing_hash is distinct from v_payload_hash then
    raise exception 'Idempotency key was already used with a different order payload' using errcode='22023';
  end if;
  if v_existing_request is not null then
    return v_existing_request;
  end if;

  -- Existing committed retries remain resolvable even if ordering is later paused.
  if not public.platform_feature_is_enabled('delivery_orders') then
    raise exception 'Restaurant ordering is temporarily unavailable' using errcode='55000';
  end if;

  -- Authorization is evaluated after an existing committed retry is resolved.
  select * into v_customer
  from public.organizations
  where id=p_customer_organization_id and account_type='customer'
  for share;
  if v_customer.id is null or not private.is_org_member(p_customer_organization_id)
     or not exists(select 1 from public.memberships m where m.organization_id=p_customer_organization_id and m.user_id=v_actor) then
    raise exception 'Customer organization membership is required' using errcode='42501';
  end if;

  select * into v_restaurant
  from public.organizations
  where id=p_restaurant_organization_id
    and account_type='restaurant'
    and is_listed=true
  for share;
  if v_restaurant.id is null then
    raise exception 'The selected restaurant is unavailable' using errcode='22023';
  end if;

  if not private.restaurant_tenant_checkout_is_entitled(p_restaurant_organization_id) then
    raise exception 'Restaurant commercial entitlement is missing, inactive, or expired' using errcode='42501';
  end if;

  -- Lock and validate the trusted road quote only after resolving an already
  -- committed idempotent retry. A retry must still return its original order.
  if p_delivery_quote_id is null then
    raise exception 'A trusted delivery quote is required' using errcode='22023';
  end if;
  select * into v_quote
  from public.restaurant_delivery_quotes
  where id=p_delivery_quote_id
  for update;
  if v_quote.id is null
     or v_quote.customer_user_id is distinct from v_actor
     or v_quote.restaurant_organization_id is distinct from p_restaurant_organization_id
     or v_quote.dropoff_latitude is distinct from p_dropoff_latitude
     or v_quote.dropoff_longitude is distinct from p_dropoff_longitude
     or v_quote.expires_at<=now()
     or v_quote.consumed_by_request_id is not null
     or v_quote.consumed_at is not null
     or v_quote.route_distance_meters<=0
     or v_quote.delivery_fee_piasters<0 then
    raise exception 'Delivery quote is invalid, expired, consumed, or does not match this checkout' using errcode='22023';
  end if;

  select * into v_pickup
  from public.restaurant_delivery_pickup_locations
  where restaurant_organization_id=p_restaurant_organization_id
  for share;
  if v_pickup.restaurant_organization_id is null
     or v_pickup.location_version is distinct from v_quote.pickup_location_version
     or v_pickup.pickup_latitude is distinct from v_quote.pickup_latitude
     or v_pickup.pickup_longitude is distinct from v_quote.pickup_longitude
     or v_pickup.gps_accuracy_m>100 then
    raise exception 'Restaurant pickup location changed; request a fresh delivery quote' using errcode='22023';
  end if;

  select * into v_policy
  from public.organization_delivery_pricing_policies
  where organization_id=p_restaurant_organization_id
  for share;
  if v_policy.organization_id is null
     or v_policy.enabled is distinct from true
     or v_policy.policy_version is distinct from v_quote.policy_version then
    raise exception 'Restaurant delivery pricing changed; request a fresh delivery quote' using errcode='22023';
  end if;

  for v_item in select value from jsonb_array_elements(p_items)
  loop
    v_item_count := v_item_count+1;
    if jsonb_typeof(v_item)<>'object'
       or coalesce(v_item->>'menu_item_id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       or coalesce(v_item->>'quantity','') !~ '^[0-9]{1,2}$' then
      raise exception 'Each cart line needs a valid menu item and quantity' using errcode='22023';
    end if;
    v_item_id := (v_item->>'menu_item_id')::uuid;
    v_quantity := (v_item->>'quantity')::integer;
    if v_quantity not between 1 and 50 then
      raise exception 'Item quantity must be between 1 and 50' using errcode='22023';
    end if;

    select * into v_menu
    from public.restaurant_menu_items
    where id=v_item_id
      and organization_id=p_restaurant_organization_id
      and is_available=true
    for share;
    if v_menu.id is null then
      raise exception 'A cart item is unavailable or does not belong to this restaurant' using errcode='22023';
    end if;

    if jsonb_typeof(v_menu.price_options)<>'array' or jsonb_typeof(v_menu.addons)<>'array' then
      raise exception 'Restaurant catalog data is invalid; contact support' using errcode='22023';
    end if;

    if jsonb_array_length(v_menu.price_options)>0 then
      v_variant_name := nullif(btrim(v_item->>'variant_name'),'');
      if v_variant_name is null then
        raise exception 'Choose a size or price option for %',v_menu.name using errcode='22023';
      end if;
      select count(*),min((opt->>'price')::numeric(12,2))
        into v_match_count,v_unit_price
      from jsonb_array_elements(v_menu.price_options) opt
      where opt->>'name'=v_variant_name
        and coalesce(opt->>'name','')<>''
        and coalesce(opt->>'price','') ~ '^[0-9]+([.][0-9]{1,2})?$';
      if v_match_count<>1 or v_unit_price is null or v_unit_price<0 then
        raise exception 'Selected price option is invalid for %',v_menu.name using errcode='22023';
      end if;
    else
      v_variant_name := coalesce(nullif(btrim(v_item->>'variant_name'),''),'السعر الأساسي');
      if v_variant_name<>'السعر الأساسي' then
        raise exception 'This item has no selectable price options' using errcode='22023';
      end if;
      v_unit_price := v_menu.price_egp;
    end if;

    v_selected_addons := coalesce(v_item->'addons','[]'::jsonb);
    if jsonb_typeof(v_selected_addons)<>'array' or jsonb_array_length(v_selected_addons)>20 then
      raise exception 'Selected add-ons must be an array of at most 20 entries' using errcode='22023';
    end if;
    select count(*)-count(distinct value) into v_bad_count
    from jsonb_array_elements_text(v_selected_addons) as a(value);
    if coalesce(v_bad_count,0)>0 then
      raise exception 'Duplicate add-ons are not allowed' using errcode='22023';
    end if;

    v_extras := 0;
    v_addon_snapshot := '[]'::jsonb;
    for v_addon_name in select value from jsonb_array_elements_text(v_selected_addons)
    loop
      select count(*),min((a->>'price')::numeric(12,2))
        into v_match_count,v_addon_price
      from jsonb_array_elements(v_menu.addons) a
      where a->>'name'=v_addon_name
        and coalesce(a->>'name','')<>''
        and coalesce(a->>'price','') ~ '^[0-9]+([.][0-9]{1,2})?$';
      if v_match_count<>1 or v_addon_price is null or v_addon_price<0 then
        raise exception 'An add-on is invalid for %',v_menu.name using errcode='22023';
      end if;
      v_extras := v_extras+v_addon_price;
      v_addon_snapshot := v_addon_snapshot||jsonb_build_array(jsonb_build_object('name',v_addon_name,'price',v_addon_price));
    end loop;

    v_line_total := round((v_unit_price+v_extras)*v_quantity,2);
    v_total := v_total+v_line_total;
    v_details := v_details||format(E'\n%s) %s — %s × %s — إضافات: %s — الإجمالي: %s جنيه',
      v_item_count,v_menu.name,v_variant_name,v_quantity,
      case when jsonb_array_length(v_addon_snapshot)=0 then 'بدون' else v_addon_snapshot::text end,
      v_line_total);
    v_order_lines := v_order_lines||jsonb_build_array(jsonb_build_object(
      'menu_item_id',v_menu.id,'item_name',v_menu.name,'variant_name',v_variant_name,
      'quantity',v_quantity,'unit_price_egp',v_unit_price,'addons',v_addon_snapshot,
      'extras_total_egp',v_extras,'line_total_egp',v_line_total
    ));
  end loop;

  if v_total<=0 or v_total>1000000 then
    raise exception 'Order total is outside the allowed range' using errcode='22023';
  end if;

  insert into public.service_requests(
    id,organization_id,created_by,request_type,targeted_provider_organization_id,
    title,details,city,budget_max,status,is_public
  ) values(
    v_request_id,p_customer_organization_id,v_actor,'food_order',p_restaurant_organization_id,
    'طلب وجبة من '||v_restaurant.name,
    'أصناف الطلب:'||v_details||E'\nإجمالي الطعام والإضافات: '||v_total||' جنيه'
      ||case when nullif(btrim(coalesce(p_order_note,'')),'') is null then '' else E'\nملاحظات العميل: '||left(btrim(p_order_note),1000) end,
    btrim(p_dropoff_city),v_total,'open',true
  );

  -- Parent row must exist before child item rows because of the live FK.
  for v_line in select value from jsonb_array_elements(v_order_lines)
  loop
    insert into public.restaurant_order_items(
      request_id,restaurant_organization_id,menu_item_id,item_name,variant_name,
      quantity,unit_price_egp,addons,extras_total_egp,line_total_egp
    ) values(
      v_request_id,p_restaurant_organization_id,(v_line->>'menu_item_id')::uuid,
      v_line->>'item_name',v_line->>'variant_name',(v_line->>'quantity')::integer,
      (v_line->>'unit_price_egp')::numeric,v_line->'addons',
      (v_line->>'extras_total_egp')::numeric,(v_line->>'line_total_egp')::numeric
    );
  end loop;

  insert into public.delivery_handoff_details(
    request_id,contact_name,contact_phone,dropoff_address,
    dropoff_latitude,dropoff_longitude,dropoff_city,updated_at
  ) values(
    v_request_id,btrim(p_contact_name),btrim(p_contact_phone),btrim(p_dropoff_address),
    p_dropoff_latitude,p_dropoff_longitude,btrim(p_dropoff_city),now()
  );

  -- Consume the quote exactly once and persist the immutable delivery-price snapshot
  -- in the same transaction as the parent order and item/handoff records.
  update public.restaurant_delivery_quotes
  set consumed_by_request_id=v_request_id,consumed_at=now()
  where id=p_delivery_quote_id
    and consumed_by_request_id is null and consumed_at is null
    and expires_at>now();
  get diagnostics v_quote_rows = row_count;
  if v_quote_rows<>1 then
    raise exception 'Delivery quote was concurrently consumed or expired' using errcode='40001';
  end if;

  insert into public.restaurant_order_delivery_fee_snapshots(
    request_id,quote_id,customer_user_id,restaurant_organization_id,
    route_distance_meters,route_duration_seconds,route_provider,route_version,
    pickup_location_version,policy_version,delivery_fee_piasters,currency,quoted_at,quote_expires_at
  ) values(
    v_request_id,v_quote.id,v_actor,p_restaurant_organization_id,
    v_quote.route_distance_meters,v_quote.route_duration_seconds,v_quote.route_provider,v_quote.route_version,
    v_quote.pickup_location_version,v_quote.policy_version,v_quote.delivery_fee_piasters,
    v_quote.currency,v_quote.quoted_at,v_quote.expires_at
  );

  -- Persist the authoritative COD amount from server-validated menu lines and
  -- the consumed route quote. The browser's displayed total is never trusted.
  select coalesce(sum(i.quantity),0)::bigint
    into v_product_unit_count
  from public.restaurant_order_items i
  where i.request_id=v_request_id;

  v_food_subtotal_piasters := round(v_total*100)::bigint;
  v_product_unit_fee_piasters := v_product_unit_count*200;
  if v_food_subtotal_piasters<100000 then
    v_product_unit_fee_piasters := least(v_product_unit_fee_piasters,1200);
  end if;
  v_expected_customer_amount_piasters :=
    v_food_subtotal_piasters + v_quote.delivery_fee_piasters + v_product_unit_fee_piasters;

  insert into public.restaurant_order_payment_snapshots(
    request_id,payment_method,food_subtotal_piasters,delivery_fee_piasters,
    product_unit_count,product_unit_fee_piasters,expected_customer_amount_piasters,currency
  ) values (
    v_request_id,'cash_on_delivery',v_food_subtotal_piasters,v_quote.delivery_fee_piasters,
    v_product_unit_count,v_product_unit_fee_piasters,v_expected_customer_amount_piasters,'EGP'
  );

  update private.food_order_mutation_requests
  set food_order_request_id=v_request_id
  where actor_user_id=v_actor and idempotency_key=p_idempotency_key;

  return v_request_id;
end;
$function$;

-- The legacy v2 RPC cannot be used to create a new order without a quote.
-- Existing retries are only resolvable through the new v3 path.
revoke all on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) from public,anon,authenticated;
revoke all on function public.create_food_order_atomic_v3(uuid,uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) from public,anon;
grant execute on function public.create_food_order_atomic_v3(uuid,uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) to authenticated;
