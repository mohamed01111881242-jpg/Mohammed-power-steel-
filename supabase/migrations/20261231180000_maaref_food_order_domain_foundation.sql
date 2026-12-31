-- Maaref restaurant order domain foundation.
-- This migration is committed to the feature branch only. Do not apply to production
-- until reviewed and exercised against a disposable Supabase database.

begin;

-- A real order lifecycle: created -> accepted -> preparing -> ready.
-- Rejection and cancellation are terminal states with mandatory reasons.
alter table public.restaurant_order_operations
  alter column status set default 'pending',
  add column if not exists stage_started_at timestamptz not null default now(),
  add column if not exists accepted_at timestamptz,
  add column if not exists preparing_at timestamptz,
  add column if not exists ready_at timestamptz,
  add column if not exists rejected_at timestamptz,
  add column if not exists cancelled_at timestamptz,
  add column if not exists rejection_reason text,
  add column if not exists cancellation_reason text;

update public.restaurant_order_operations
set stage_started_at = updated_at,
    accepted_at = case when status in ('confirmed','preparing','ready') then coalesce(accepted_at, updated_at) else accepted_at end,
    preparing_at = case when status in ('preparing','ready') then coalesce(preparing_at, updated_at) else preparing_at end,
    ready_at = case when status = 'ready' then coalesce(ready_at, updated_at) else ready_at end;

alter table public.restaurant_order_operations
  drop constraint if exists restaurant_order_operations_status_check;
alter table public.restaurant_order_operations
  add constraint restaurant_order_operations_status_check
  check (status = any (array['pending','confirmed','preparing','ready','rejected','cancelled']::text[]));
alter table public.restaurant_order_operations
  add constraint restaurant_order_operations_rejection_reason_check
  check (rejection_reason is null or char_length(rejection_reason) <= 500),
  add constraint restaurant_order_operations_cancellation_reason_check
  check (cancellation_reason is null or char_length(cancellation_reason) <= 500);

create table if not exists public.restaurant_menu_item_inventory (
  menu_item_id uuid not null references public.restaurant_menu_items(id) on delete cascade,
  restaurant_organization_id uuid not null references public.organizations(id) on delete cascade,
  variant_name text not null default 'السعر الأساسي',
  track_inventory boolean not null default false,
  quantity_on_hand integer not null default 0 check (quantity_on_hand >= 0),
  is_available boolean not null default true,
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now(),
  primary key (menu_item_id, variant_name),
  constraint restaurant_menu_item_inventory_variant_name_check
    check (char_length(btrim(variant_name)) between 1 and 120)
);

create index if not exists restaurant_menu_item_inventory_org_idx
  on public.restaurant_menu_item_inventory (restaurant_organization_id, menu_item_id);

alter table public.restaurant_menu_item_inventory enable row level security;

drop policy if exists restaurant_inventory_manager_read on public.restaurant_menu_item_inventory;
create policy restaurant_inventory_manager_read
on public.restaurant_menu_item_inventory for select to authenticated
using (private.has_org_role(restaurant_organization_id, array['owner','admin','manager']));

drop policy if exists restaurant_inventory_manager_insert on public.restaurant_menu_item_inventory;
create policy restaurant_inventory_manager_insert
on public.restaurant_menu_item_inventory for insert to authenticated
with check (
  private.has_org_role(restaurant_organization_id, array['owner','admin','manager'])
  and exists (
    select 1 from public.restaurant_menu_items m
    where m.id = menu_item_id and m.organization_id = restaurant_organization_id
  )
);

drop policy if exists restaurant_inventory_manager_update on public.restaurant_menu_item_inventory;
create policy restaurant_inventory_manager_update
on public.restaurant_menu_item_inventory for update to authenticated
using (private.has_org_role(restaurant_organization_id, array['owner','admin','manager']))
with check (
  private.has_org_role(restaurant_organization_id, array['owner','admin','manager'])
  and exists (
    select 1 from public.restaurant_menu_items m
    where m.id = menu_item_id and m.organization_id = restaurant_organization_id
  )
);

revoke all on table public.restaurant_menu_item_inventory from anon, authenticated;
grant select, insert, update on table public.restaurant_menu_item_inventory to authenticated;

create table if not exists public.restaurant_order_stage_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.service_requests(id) on delete cascade,
  restaurant_organization_id uuid not null references public.organizations(id) on delete cascade,
  from_status text,
  to_status text not null check (to_status = any (array['pending','confirmed','preparing','ready','rejected','cancelled']::text[])),
  actor_user_id uuid references auth.users(id) on delete set null,
  reason text,
  created_at timestamptz not null default now(),
  constraint restaurant_order_stage_events_reason_check
    check (reason is null or char_length(reason) <= 500)
);

create index if not exists restaurant_order_stage_events_request_idx
  on public.restaurant_order_stage_events (request_id, created_at);

alter table public.restaurant_order_stage_events enable row level security;

drop policy if exists restaurant_order_stage_events_parties_read on public.restaurant_order_stage_events;
create policy restaurant_order_stage_events_parties_read
on public.restaurant_order_stage_events for select to authenticated
using (
  exists (
    select 1 from public.service_requests r
    where r.id = request_id
      and (r.created_by = (select auth.uid()) or private.is_org_member(r.organization_id))
  )
  or private.has_org_role(restaurant_organization_id, array['owner','admin','manager'])
);

revoke all on table public.restaurant_order_stage_events from anon, authenticated;
grant select on table public.restaurant_order_stage_events to authenticated;

-- Internal idempotency ledger: clients cannot read or mutate it directly.
create table if not exists private.food_order_idempotency (
  user_id uuid not null references auth.users(id) on delete cascade,
  idempotency_key uuid not null,
  payload_fingerprint text not null,
  request_id uuid references public.service_requests(id) on delete set null,
  created_at timestamptz not null default now(),
  primary key (user_id, idempotency_key)
);
revoke all on table private.food_order_idempotency from public, anon, authenticated;

create table if not exists private.restaurant_order_inventory_reservations (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.service_requests(id) on delete restrict,
  menu_item_id uuid not null references public.restaurant_menu_items(id) on delete restrict,
  restaurant_organization_id uuid not null references public.organizations(id) on delete cascade,
  variant_name text not null,
  quantity integer not null check (quantity > 0),
  created_at timestamptz not null default now()
);
create index if not exists restaurant_order_inventory_reservations_request_idx
  on private.restaurant_order_inventory_reservations(request_id);
revoke all on table private.restaurant_order_inventory_reservations from public, anon, authenticated;

create or replace function public.create_food_order_atomic_v2(
  p_idempotency_key uuid,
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
  v_user_id uuid := (select auth.uid());
  v_restaurant_name text;
  v_request_id uuid;
  v_fingerprint text;
  v_existing_fingerprint text;
  v_existing_request_id uuid;
  v_item jsonb;
  v_addon jsonb;
  v_menu public.restaurant_menu_items%rowtype;
  v_menu_item_id uuid;
  v_quantity integer;
  v_variant_name text;
  v_unit_price numeric(12,2);
  v_extras_total numeric(12,2);
  v_addon_price numeric(12,2);
  v_line_total numeric(12,2);
  v_addon_names text[];
  v_inventory public.restaurant_menu_item_inventory%rowtype;
  v_item_count integer := 0;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if p_idempotency_key is null then
    raise exception 'An idempotency key is required';
  end if;
  if not public.platform_feature_is_enabled('delivery_orders') then
    raise exception 'Restaurant food ordering is temporarily unavailable';
  end if;
  if not private.is_org_member(p_customer_organization_id)
     or not exists (
       select 1 from public.organizations o
       where o.id = p_customer_organization_id and o.account_type = 'customer'
     ) then
    raise exception 'Customer organization access required' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.organizations o
    where o.id = p_restaurant_organization_id
      and o.account_type = 'restaurant'
      and o.is_listed = true
  ) then
    raise exception 'Selected restaurant is unavailable';
  end if;
  if nullif(btrim(p_contact_name), '') is null
     or length(regexp_replace(coalesce(p_contact_phone, ''), '[^0-9]', '', 'g')) not between 8 and 15
     or nullif(btrim(p_dropoff_address), '') is null
     or nullif(btrim(p_dropoff_city), '') is null
     or p_dropoff_latitude is null or p_dropoff_latitude not between -90 and 90
     or p_dropoff_longitude is null or p_dropoff_longitude not between -180 and 180 then
    raise exception 'Valid contact, address, city and map coordinates are required';
  end if;
  if jsonb_typeof(p_items) is distinct from 'array' then
    raise exception 'Order items must be an array';
  end if;
  if jsonb_array_length(p_items) < 1 or jsonb_array_length(p_items) > 50 then
    raise exception 'The order must contain between 1 and 50 item lines';
  end if;

  select o.name into v_restaurant_name
  from public.organizations o where o.id = p_restaurant_organization_id;

  v_fingerprint := md5(jsonb_build_object(
    'customer_organization_id', p_customer_organization_id,
    'restaurant_organization_id', p_restaurant_organization_id,
    'contact_name', btrim(p_contact_name),
    'contact_phone', btrim(p_contact_phone),
    'dropoff_address', btrim(p_dropoff_address),
    'dropoff_latitude', p_dropoff_latitude,
    'dropoff_longitude', p_dropoff_longitude,
    'dropoff_city', btrim(p_dropoff_city),
    'items', p_items,
    'order_note', left(btrim(coalesce(p_order_note, '')), 1000)
  )::text);

  insert into private.food_order_idempotency(user_id, idempotency_key, payload_fingerprint)
  values (v_user_id, p_idempotency_key, v_fingerprint)
  on conflict (user_id, idempotency_key) do nothing;

  select payload_fingerprint, request_id
    into v_existing_fingerprint, v_existing_request_id
  from private.food_order_idempotency
  where user_id = v_user_id and idempotency_key = p_idempotency_key
  for update;

  if v_existing_fingerprint is distinct from v_fingerprint then
    raise exception 'This idempotency key was already used for a different order payload';
  end if;
  if v_existing_request_id is not null then
    return v_existing_request_id;
  end if;

  v_request_id := gen_random_uuid();
  insert into public.service_requests (
    id, organization_id, created_by, request_type, title, details, city,
    status, is_public, targeted_provider_organization_id
  ) values (
    v_request_id, p_customer_organization_id, v_user_id, 'food_order',
    left('طلب طعام من ' || coalesce(v_restaurant_name, 'المطعم'), 200),
    left(btrim(coalesce(p_order_note, '')), 1000),
    btrim(p_dropoff_city), 'open', false, p_restaurant_organization_id
  );

  insert into public.delivery_handoff_details (
    request_id, contact_name, contact_phone, dropoff_address,
    dropoff_latitude, dropoff_longitude, dropoff_city, updated_at
  ) values (
    v_request_id, btrim(p_contact_name), btrim(p_contact_phone),
    btrim(p_dropoff_address), p_dropoff_latitude, p_dropoff_longitude,
    btrim(p_dropoff_city), now()
  );

  for v_item in select value from jsonb_array_elements(p_items)
  loop
    v_item_count := v_item_count + 1;
    if jsonb_typeof(v_item) is distinct from 'object'
       or coalesce(v_item->>'menu_item_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}
    v_quantity := (v_item->>'quantity')::integer;
    v_variant_name := left(btrim(coalesce(v_item->>'variant_name', 'السعر الأساسي')), 120);
    select * into v_menu
    from public.restaurant_menu_items m
    where m.id = v_menu_item_id
      and m.organization_id = p_restaurant_organization_id
      and m.is_available = true
    for share;
    if not found then
      raise exception 'A selected menu item is no longer available';
    end if;

    if jsonb_typeof(coalesce(v_menu.price_options, '[]'::jsonb)) is distinct from 'array' then
      raise exception 'Restaurant price options are misconfigured';
    end if;
    if jsonb_array_length(coalesce(v_menu.price_options, '[]'::jsonb)) > 0 then
      select (option_row->>'price')::numeric(12,2)
        into v_unit_price
      from jsonb_array_elements(v_menu.price_options) option_row
      where option_row->>'name' = v_variant_name
        and jsonb_typeof(option_row->'price') = 'number'
      limit 1;
      if v_unit_price is null then
        raise exception 'A selected size or price option is no longer available';
      end if;
    else
      if v_variant_name <> 'السعر الأساسي' then
        raise exception 'The selected price option is not valid for this item';
      end if;
      v_unit_price := round(v_menu.price_egp, 2);
    end if;
    if v_unit_price < 0 then
      raise exception 'Invalid menu item price';
    end if;

    v_addon_names := array[]::text[];
    v_extras_total := 0;
    for v_addon in select value from jsonb_array_elements(coalesce(v_item->'addons', '[]'::jsonb))
    loop
      if jsonb_typeof(v_addon) is distinct from 'string' then
        raise exception 'Invalid add-on selection';
      end if;
      if nullif(btrim(v_addon #>> '{}'), '') is null
         or btrim(v_addon #>> '{}') = any(v_addon_names) then
        raise exception 'Duplicate or empty add-on selection';
      end if;
      v_addon_names := array_append(v_addon_names, btrim(v_addon #>> '{}'));
      select coalesce((case
        when jsonb_typeof(menu_addon) = 'object' then menu_addon->>'price'
        else '0'
      end)::numeric(12,2), 0)
        into v_addon_price
      from jsonb_array_elements(coalesce(v_menu.addons, '[]'::jsonb)) menu_addon
      where case
        when jsonb_typeof(menu_addon) = 'string' then menu_addon #>> '{}'
        else menu_addon->>'name'
      end = btrim(v_addon #>> '{}')
      limit 1;
      if not found then
        raise exception 'A selected add-on is no longer available';
      end if;
      if v_addon_price < 0 then
        raise exception 'Invalid add-on price';
      end if;
      v_extras_total := v_extras_total + v_addon_price;
    end loop;

    select * into v_inventory
    from public.restaurant_menu_item_inventory i
    where i.menu_item_id = v_menu_item_id
      and i.restaurant_organization_id = p_restaurant_organization_id
      and i.variant_name = v_variant_name
    for update;
    if found then
      if not v_inventory.is_available then
        raise exception 'A selected item size is currently unavailable';
      end if;
      if v_inventory.track_inventory then
        if v_inventory.quantity_on_hand < v_quantity then
          raise exception 'Insufficient stock for %', v_menu.name;
        end if;
        update public.restaurant_menu_item_inventory
        set quantity_on_hand = quantity_on_hand - v_quantity,
            updated_by = null,
            updated_at = now()
        where menu_item_id = v_menu_item_id
          and variant_name = v_variant_name;
        insert into private.restaurant_order_inventory_reservations (
          request_id, menu_item_id, restaurant_organization_id, variant_name, quantity
        ) values (
          v_request_id, v_menu_item_id, p_restaurant_organization_id, v_variant_name, v_quantity
        );
      end if;
    end if;

    v_line_total := round((v_unit_price + v_extras_total) * v_quantity, 2);
    insert into public.restaurant_order_items (
      request_id, restaurant_organization_id, menu_item_id,
      item_name, variant_name, quantity, unit_price_egp,
      addons, extras_total_egp, line_total_egp
    ) values (
      v_request_id, p_restaurant_organization_id, v_menu_item_id,
      v_menu.name, v_variant_name, v_quantity, v_unit_price,
      to_jsonb(v_addon_names), v_extras_total, v_line_total
    );
  end loop;

  insert into public.restaurant_order_operations (
    request_id, restaurant_organization_id, status, prep_minutes,
    kitchen_note, updated_by, stage_started_at
  ) values (
    v_request_id, p_restaurant_organization_id, 'pending', 20,
    '', null, now()
  );

  insert into public.restaurant_order_stage_events (
    request_id, restaurant_organization_id, from_status, to_status, actor_user_id
  ) values (v_request_id, p_restaurant_organization_id, null, 'pending', v_user_id);

  update private.food_order_idempotency
  set request_id = v_request_id
  where user_id = v_user_id and idempotency_key = p_idempotency_key;

  return v_request_id;
end;
$function$;

revoke all on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) from public, anon;
grant execute on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) to authenticated;

create or replace function public.update_restaurant_order_stage_v2(
  p_restaurant_organization_id uuid,
  p_request_id uuid,
  p_status text,
  p_prep_minutes integer default null,
  p_kitchen_note text default null,
  p_reason text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_current text;
  v_next text := p_status;
  v_now timestamptz := now();
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_restaurant_organization_id, array['owner','admin','manager'])
     or not exists (
       select 1 from public.organizations
       where id = p_restaurant_organization_id and account_type = 'restaurant'
     ) then
    raise exception 'Restaurant manager access required' using errcode = '42501';
  end if;
  if v_next not in ('confirmed','preparing','ready','rejected','cancelled') then
    raise exception 'Invalid restaurant order stage';
  end if;
  if p_prep_minutes is not null and p_prep_minutes not between 5 and 240 then
    raise exception 'Preparation time must be between 5 and 240 minutes';
  end if;
  if v_next in ('rejected','cancelled') and nullif(btrim(p_reason), '') is null then
    raise exception 'A reason is required for rejection or cancellation';
  end if;
  if p_reason is not null and char_length(p_reason) > 500 then
    raise exception 'The reason is too long';
  end if;

  select op.status into v_current
  from public.restaurant_order_operations op
  join public.service_requests r on r.id = op.request_id
  where op.request_id = p_request_id
    and op.restaurant_organization_id = p_restaurant_organization_id
    and r.request_type = 'food_order'
    and r.targeted_provider_organization_id = p_restaurant_organization_id
  for update of op;
  if v_current is null then
    raise exception 'Restaurant order not found' using errcode = 'P0002';
  end if;
  if v_next = v_current then
    return v_current;
  end if;

  if not (
    (v_current = 'pending' and v_next in ('confirmed','rejected')) or
    (v_current = 'confirmed' and v_next in ('preparing','cancelled')) or
    (v_current = 'preparing' and v_next in ('ready','cancelled'))
  ) then
    raise exception 'Invalid order transition: % -> %', v_current, v_next;
  end if;

  update public.restaurant_order_operations
  set status = v_next,
      prep_minutes = coalesce(p_prep_minutes, prep_minutes),
      kitchen_note = coalesce(left(p_kitchen_note, 1000), kitchen_note),
      updated_by = (select auth.uid()),
      updated_at = v_now,
      stage_started_at = v_now,
      accepted_at = case when v_next = 'confirmed' then v_now else accepted_at end,
      preparing_at = case when v_next = 'preparing' then v_now else preparing_at end,
      ready_at = case when v_next = 'ready' then v_now else ready_at end,
      rejected_at = case when v_next = 'rejected' then v_now else rejected_at end,
      cancelled_at = case when v_next = 'cancelled' then v_now else cancelled_at end,
      rejection_reason = case when v_next = 'rejected' then left(btrim(p_reason), 500) else rejection_reason end,
      cancellation_reason = case when v_next = 'cancelled' then left(btrim(p_reason), 500) else cancellation_reason end
  where request_id = p_request_id
    and restaurant_organization_id = p_restaurant_organization_id;

  if v_next in ('rejected','cancelled') then
    update public.restaurant_menu_item_inventory i
    set quantity_on_hand = i.quantity_on_hand + reservations.quantity,
        updated_by = null,
        updated_at = v_now
    from (
      select menu_item_id, variant_name, sum(quantity)::integer as quantity
      from private.restaurant_order_inventory_reservations
      where request_id = p_request_id
      group by menu_item_id, variant_name
    ) reservations
    where i.menu_item_id = reservations.menu_item_id
      and i.restaurant_organization_id = p_restaurant_organization_id
      and i.variant_name = reservations.variant_name;

    delete from private.restaurant_order_inventory_reservations
    where request_id = p_request_id;
  elsif v_next = 'ready' then
    delete from private.restaurant_order_inventory_reservations
    where request_id = p_request_id;
  end if;

  insert into public.restaurant_order_stage_events (
    request_id, restaurant_organization_id, from_status, to_status,
    actor_user_id, reason
  ) values (
    p_request_id, p_restaurant_organization_id, v_current, v_next,
    (select auth.uid()), case when v_next in ('rejected','cancelled') then left(btrim(p_reason), 500) else null end
  );

  return v_next;
end;
$function$;

revoke all on function public.update_restaurant_order_stage_v2(uuid,uuid,text,integer,text,text) from public, anon;
grant execute on function public.update_restaurant_order_stage_v2(uuid,uuid,text,integer,text,text) to authenticated;

create or replace function public.customer_cancel_pending_food_order(
  p_request_id uuid,
  p_reason text default 'Customer cancelled before restaurant acceptance'
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_restaurant_organization_id uuid;
  v_current text;
  v_now timestamptz := now();
  v_reason text := left(coalesce(nullif(btrim(p_reason), ''), 'Customer cancelled before restaurant acceptance'), 500);
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select op.restaurant_organization_id, op.status
    into v_restaurant_organization_id, v_current
  from public.restaurant_order_operations op
  join public.service_requests r on r.id = op.request_id
  where op.request_id = p_request_id
    and r.request_type = 'food_order'
    and r.created_by = v_user_id
    and r.status = 'open'
  for update of op, r;

  if v_restaurant_organization_id is null then
    raise exception 'Food order not found' using errcode = 'P0002';
  end if;
  if v_current <> 'pending' then
    raise exception 'A food order can only be cancelled by the customer before restaurant acceptance';
  end if;

  update public.restaurant_order_operations
  set status = 'cancelled',
      cancellation_reason = v_reason,
      cancelled_at = v_now,
      stage_started_at = v_now,
      updated_at = v_now,
      updated_by = v_user_id
  where request_id = p_request_id
    and restaurant_organization_id = v_restaurant_organization_id;

  update public.restaurant_menu_item_inventory i
  set quantity_on_hand = i.quantity_on_hand + reservations.quantity,
      updated_by = null,
      updated_at = v_now
  from (
    select menu_item_id, variant_name, sum(quantity)::integer as quantity
    from private.restaurant_order_inventory_reservations
    where request_id = p_request_id
    group by menu_item_id, variant_name
  ) reservations
  where i.menu_item_id = reservations.menu_item_id
    and i.restaurant_organization_id = v_restaurant_organization_id
    and i.variant_name = reservations.variant_name;

  delete from private.restaurant_order_inventory_reservations
  where request_id = p_request_id;

  update public.service_requests
  set status = 'cancelled', updated_at = v_now
  where id = p_request_id and created_by = v_user_id and status = 'open';

  insert into public.restaurant_order_stage_events (
    request_id, restaurant_organization_id, from_status, to_status, actor_user_id, reason
  ) values (
    p_request_id, v_restaurant_organization_id, 'pending', 'cancelled', v_user_id, v_reason
  );

  return true;
end;
$function$;

revoke all on function public.customer_cancel_pending_food_order(uuid,text) from public, anon;
grant execute on function public.customer_cancel_pending_food_order(uuid,text) to authenticated;

create or replace function public.list_restaurant_orders_v2(
  p_restaurant_organization_id uuid,
  p_limit integer default 80
)
returns table (
  request_id uuid,
  request_title text,
  request_details text,
  request_city text,
  request_created_at timestamptz,
  request_status text,
  order_status text,
  prep_minutes integer,
  kitchen_note text,
  food_total numeric,
  items jsonb,
  kitchen_updated_at timestamptz,
  accepted_at timestamptz,
  preparing_at timestamptz,
  ready_at timestamptz,
  rejection_reason text,
  cancellation_reason text,
  dropoff_city text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_restaurant_organization_id, array['owner','admin','manager'])
     or not exists (
       select 1 from public.organizations
       where id = p_restaurant_organization_id and account_type = 'restaurant'
     ) then
    raise exception 'Restaurant manager access required' using errcode = '42501';
  end if;

  return query
  select r.id, r.title, r.details, r.city, r.created_at, r.status,
    coalesce(op.status, 'pending'),
    coalesce(op.prep_minutes, 20),
    coalesce(op.kitchen_note, ''),
    coalesce(lines.total, 0)::numeric,
    coalesce(lines.items, '[]'::jsonb),
    op.stage_started_at, op.accepted_at, op.preparing_at, op.ready_at,
    op.rejection_reason, op.cancellation_reason, h.dropoff_city
  from public.service_requests r
  left join public.restaurant_order_operations op
    on op.request_id = r.id and op.restaurant_organization_id = p_restaurant_organization_id
  left join public.delivery_handoff_details h on h.request_id = r.id
  left join lateral (
    select sum(i.line_total_egp)::numeric as total,
      jsonb_agg(jsonb_build_object(
        'name', i.item_name, 'variant', i.variant_name, 'quantity', i.quantity,
        'unit_price', i.unit_price_egp, 'extras', i.extras_total_egp,
        'line_total', i.line_total_egp, 'addons', i.addons
      ) order by i.created_at) as items
    from public.restaurant_order_items i
    where i.request_id = r.id
      and i.restaurant_organization_id = p_restaurant_organization_id
  ) lines on true
  where r.request_type = 'food_order'
    and r.targeted_provider_organization_id = p_restaurant_organization_id
    and exists (
      select 1 from public.restaurant_order_items i
      where i.request_id = r.id
        and i.restaurant_organization_id = p_restaurant_organization_id
    )
  order by r.created_at desc
  limit greatest(1, least(coalesce(p_limit, 80), 200));
end;
$function$;

revoke all on function public.list_restaurant_orders_v2(uuid,integer) from public, anon;
grant execute on function public.list_restaurant_orders_v2(uuid,integer) to authenticated;

-- Customer progress must not depend on a separately-created offer row:
-- the atomic checkout creates the order, items, handoff and restaurant workflow
-- in one transaction. The restaurant's acceptance is represented by the stage.
create or replace function public.list_customer_food_order_progress(p_request_ids uuid[])
returns table (
  request_id uuid,
  restaurant_organization_id uuid,
  restaurant_name text,
  restaurant_status text,
  prep_minutes integer,
  kitchen_updated_at timestamptz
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
  select r.id, o.id, o.name,
    coalesce(op.status, 'pending'),
    coalesce(op.prep_minutes, 20),
    op.stage_started_at
  from public.service_requests r
  join public.organizations o
    on o.id = r.targeted_provider_organization_id and o.account_type = 'restaurant'
  left join public.restaurant_order_operations op
    on op.request_id = r.id and op.restaurant_organization_id = o.id
  where r.id = any(coalesce(p_request_ids, '{}'::uuid[]))
    and r.request_type = 'food_order'
    and r.created_by = (select auth.uid());
end;
$function$;

revoke all on function public.list_customer_food_order_progress(uuid[]) from public, anon;
grant execute on function public.list_customer_food_order_progress(uuid[]) to authenticated;

-- Keep the customer's delivery progress visible from the atomic order record;
-- it must not depend on a separate accepted-offer row.
create or replace function private.list_customer_food_order_delivery_progress_impl(p_request_ids uuid[])
returns table (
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
    coalesce(op.status, 'pending'),
    coalesce(op.prep_minutes, 20), op.stage_started_at,
    case
      when d.id is null then 'not_created'
      when d.status = 'completed' then 'delivered'
      when d.status = 'cancelled' then 'cancelled'
      when pa.status is not null then pa.status
      when ca.status is not null then ca.status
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
    coalesce(pa.display_name, pa.full_name, ca.display_name, ca.full_name),
    greatest(
      coalesce(d.updated_at, '-infinity'::timestamptz),
      coalesce(pa.assignment_updated_at, '-infinity'::timestamptz),
      coalesce(ca.assignment_updated_at, '-infinity'::timestamptz),
      coalesce(op.stage_started_at, '-infinity'::timestamptz)
    )
  from owned_food_orders f
  join public.organizations o
    on o.id = f.targeted_provider_organization_id and o.account_type = 'restaurant'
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

-- Cloud-backed customer addresses: account-scoped, bounded and RLS protected.
create table if not exists public.customer_delivery_addresses (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  label text not null,
  contact_name text not null,
  contact_phone text not null,
  city text not null,
  address_line text not null,
  building_number text not null,
  floor text not null default '',
  latitude double precision not null,
  longitude double precision not null,
  is_default boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint customer_delivery_addresses_label_check check (char_length(btrim(label)) between 1 and 40),
  constraint customer_delivery_addresses_contact_check check (char_length(btrim(contact_name)) between 2 and 120),
  constraint customer_delivery_addresses_phone_check check (length(regexp_replace(contact_phone, '[^0-9]', '', 'g')) between 8 and 15),
  constraint customer_delivery_addresses_city_check check (char_length(btrim(city)) between 1 and 120),
  constraint customer_delivery_addresses_address_check check (char_length(btrim(address_line)) between 1 and 300),
  constraint customer_delivery_addresses_building_check check (char_length(btrim(building_number)) between 1 and 40),
  constraint customer_delivery_addresses_latitude_check check (latitude between -90 and 90),
  constraint customer_delivery_addresses_longitude_check check (longitude between -180 and 180)
);

create unique index if not exists customer_delivery_addresses_user_label_uidx
  on public.customer_delivery_addresses(user_id, lower(label));
create unique index if not exists customer_delivery_addresses_one_default_uidx
  on public.customer_delivery_addresses(user_id) where is_default;
create index if not exists customer_delivery_addresses_user_recent_idx
  on public.customer_delivery_addresses(user_id, updated_at desc);

drop trigger if exists customer_delivery_addresses_set_updated_at on public.customer_delivery_addresses;
create trigger customer_delivery_addresses_set_updated_at
before update on public.customer_delivery_addresses
for each row execute function public.set_updated_at();

alter table public.customer_delivery_addresses enable row level security;
drop policy if exists customer_delivery_addresses_owner_read on public.customer_delivery_addresses;
create policy customer_delivery_addresses_owner_read
on public.customer_delivery_addresses for select to authenticated
using (user_id = (select auth.uid()));

revoke all on table public.customer_delivery_addresses from anon, authenticated;
grant select on table public.customer_delivery_addresses to authenticated;

create or replace function public.save_customer_delivery_address(
  p_address_id uuid,
  p_label text,
  p_contact_name text,
  p_contact_phone text,
  p_city text,
  p_address_line text,
  p_building_number text,
  p_floor text,
  p_latitude double precision,
  p_longitude double precision,
  p_is_default boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_id uuid;
  v_count integer;
  v_make_default boolean;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if nullif(btrim(p_label), '') is null or char_length(btrim(p_label)) > 40
     or nullif(btrim(p_contact_name), '') is null
     or length(regexp_replace(coalesce(p_contact_phone, ''), '[^0-9]', '', 'g')) not between 8 and 15
     or nullif(btrim(p_city), '') is null
     or nullif(btrim(p_address_line), '') is null
     or nullif(btrim(p_building_number), '') is null
     or p_latitude is null or p_latitude not between -90 and 90
     or p_longitude is null or p_longitude not between -180 and 180 then
    raise exception 'Complete and validate all required address fields';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_user_id::text, 0));
  select count(*) into v_count
  from public.customer_delivery_addresses a where a.user_id = v_user_id;

  if p_address_id is null then
    if v_count >= 8 then
      raise exception 'A maximum of eight saved addresses is allowed';
    end if;
    v_make_default := coalesce(p_is_default, false) or v_count = 0;
    if v_make_default then
      update public.customer_delivery_addresses set is_default = false where user_id = v_user_id;
    end if;
    insert into public.customer_delivery_addresses (
      user_id, label, contact_name, contact_phone, city, address_line,
      building_number, floor, latitude, longitude, is_default
    ) values (
      v_user_id, btrim(p_label), btrim(p_contact_name), btrim(p_contact_phone),
      btrim(p_city), btrim(p_address_line), btrim(p_building_number),
      left(btrim(coalesce(p_floor, '')), 40), p_latitude, p_longitude, v_make_default
    ) returning id into v_id;
    return v_id;
  end if;

  perform 1 from public.customer_delivery_addresses a
  where a.id = p_address_id and a.user_id = v_user_id
  for update;
  if not found then
    raise exception 'Saved address not found' using errcode = '42501';
  end if;

  v_make_default := coalesce(p_is_default, false);
  if v_make_default then
    update public.customer_delivery_addresses set is_default = false
    where user_id = v_user_id and id <> p_address_id;
  elsif not exists (
    select 1 from public.customer_delivery_addresses a
    where a.user_id = v_user_id and a.is_default and a.id <> p_address_id
  ) then
    v_make_default := true;
  end if;

  update public.customer_delivery_addresses
  set label = btrim(p_label),
      contact_name = btrim(p_contact_name),
      contact_phone = btrim(p_contact_phone),
      city = btrim(p_city),
      address_line = btrim(p_address_line),
      building_number = btrim(p_building_number),
      floor = left(btrim(coalesce(p_floor, '')), 40),
      latitude = p_latitude,
      longitude = p_longitude,
      is_default = v_make_default,
      updated_at = now()
  where id = p_address_id and user_id = v_user_id
  returning id into v_id;
  return v_id;
end;
$function$;

revoke all on function public.save_customer_delivery_address(uuid,text,text,text,text,text,text,text,double precision,double precision,boolean) from public, anon;
grant execute on function public.save_customer_delivery_address(uuid,text,text,text,text,text,text,text,double precision,double precision,boolean) to authenticated;

create or replace function public.delete_customer_delivery_address(p_address_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_was_default boolean;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(v_user_id::text, 0));
  select a.is_default into v_was_default
  from public.customer_delivery_addresses a
  where a.id = p_address_id and a.user_id = v_user_id
  for update;
  if not found then
    return false;
  end if;
  delete from public.customer_delivery_addresses
  where id = p_address_id and user_id = v_user_id;
  if v_was_default then
    update public.customer_delivery_addresses
    set is_default = true
    where id = (
      select a.id from public.customer_delivery_addresses a
      where a.user_id = v_user_id
      order by a.updated_at desc, a.created_at desc
      limit 1
    );
  end if;
  return true;
end;
$function$;

revoke all on function public.delete_customer_delivery_address(uuid) from public, anon;
grant execute on function public.delete_customer_delivery_address(uuid) to authenticated;

-- Realtime stage events allow the restaurant and customer clients to subscribe
-- to authoritative state transitions instead of polling guessed UI state.
do $publication$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'restaurant_order_stage_events'
    ) then
      alter publication supabase_realtime add table public.restaurant_order_stage_events;
    end if;
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'restaurant_order_operations'
    ) then
      alter publication supabase_realtime add table public.restaurant_order_operations;
    end if;
  end if;
end;
$publication$;

commit;

       or coalesce(v_item->>'quantity', '') !~ '^(?:[1-9]|[1-4][0-9]|50)
    v_quantity := (v_item->>'quantity')::integer;
    v_variant_name := left(btrim(coalesce(v_item->>'variant_name', 'السعر الأساسي')), 120);
    select * into v_menu
    from public.restaurant_menu_items m
    where m.id = v_menu_item_id
      and m.organization_id = p_restaurant_organization_id
      and m.is_available = true
    for share;
    if not found then
      raise exception 'A selected menu item is no longer available';
    end if;

    if jsonb_typeof(coalesce(v_menu.price_options, '[]'::jsonb)) is distinct from 'array' then
      raise exception 'Restaurant price options are misconfigured';
    end if;
    if jsonb_array_length(coalesce(v_menu.price_options, '[]'::jsonb)) > 0 then
      select (option_row->>'price')::numeric(12,2)
        into v_unit_price
      from jsonb_array_elements(v_menu.price_options) option_row
      where option_row->>'name' = v_variant_name
        and jsonb_typeof(option_row->'price') = 'number'
      limit 1;
      if v_unit_price is null then
        raise exception 'A selected size or price option is no longer available';
      end if;
    else
      if v_variant_name <> 'السعر الأساسي' then
        raise exception 'The selected price option is not valid for this item';
      end if;
      v_unit_price := round(v_menu.price_egp, 2);
    end if;
    if v_unit_price < 0 then
      raise exception 'Invalid menu item price';
    end if;

    v_addon_names := array[]::text[];
    v_extras_total := 0;
    for v_addon in select value from jsonb_array_elements(coalesce(v_item->'addons', '[]'::jsonb))
    loop
      if jsonb_typeof(v_addon) is distinct from 'string' then
        raise exception 'Invalid add-on selection';
      end if;
      if nullif(btrim(v_addon #>> '{}'), '') is null
         or btrim(v_addon #>> '{}') = any(v_addon_names) then
        raise exception 'Duplicate or empty add-on selection';
      end if;
      v_addon_names := array_append(v_addon_names, btrim(v_addon #>> '{}'));
      select coalesce((case
        when jsonb_typeof(menu_addon) = 'object' then menu_addon->>'price'
        else '0'
      end)::numeric(12,2), 0)
        into v_addon_price
      from jsonb_array_elements(coalesce(v_menu.addons, '[]'::jsonb)) menu_addon
      where case
        when jsonb_typeof(menu_addon) = 'string' then menu_addon #>> '{}'
        else menu_addon->>'name'
      end = btrim(v_addon #>> '{}')
      limit 1;
      if not found then
        raise exception 'A selected add-on is no longer available';
      end if;
      if v_addon_price < 0 then
        raise exception 'Invalid add-on price';
      end if;
      v_extras_total := v_extras_total + v_addon_price;
    end loop;

    select * into v_inventory
    from public.restaurant_menu_item_inventory i
    where i.menu_item_id = v_menu_item_id
      and i.restaurant_organization_id = p_restaurant_organization_id
      and i.variant_name = v_variant_name
    for update;
    if found then
      if not v_inventory.is_available then
        raise exception 'A selected item size is currently unavailable';
      end if;
      if v_inventory.track_inventory then
        if v_inventory.quantity_on_hand < v_quantity then
          raise exception 'Insufficient stock for %', v_menu.name;
        end if;
        update public.restaurant_menu_item_inventory
        set quantity_on_hand = quantity_on_hand - v_quantity,
            updated_by = null,
            updated_at = now()
        where menu_item_id = v_menu_item_id
          and variant_name = v_variant_name;
        insert into private.restaurant_order_inventory_reservations (
          request_id, menu_item_id, restaurant_organization_id, variant_name, quantity
        ) values (
          v_request_id, v_menu_item_id, p_restaurant_organization_id, v_variant_name, v_quantity
        );
      end if;
    end if;

    v_line_total := round((v_unit_price + v_extras_total) * v_quantity, 2);
    insert into public.restaurant_order_items (
      request_id, restaurant_organization_id, menu_item_id,
      item_name, variant_name, quantity, unit_price_egp,
      addons, extras_total_egp, line_total_egp
    ) values (
      v_request_id, p_restaurant_organization_id, v_menu_item_id,
      v_menu.name, v_variant_name, v_quantity, v_unit_price,
      to_jsonb(v_addon_names), v_extras_total, v_line_total
    );
  end loop;

  insert into public.restaurant_order_operations (
    request_id, restaurant_organization_id, status, prep_minutes,
    kitchen_note, updated_by, stage_started_at
  ) values (
    v_request_id, p_restaurant_organization_id, 'pending', 20,
    '', null, now()
  );

  insert into public.restaurant_order_stage_events (
    request_id, restaurant_organization_id, from_status, to_status, actor_user_id
  ) values (v_request_id, p_restaurant_organization_id, null, 'pending', v_user_id);

  update private.food_order_idempotency
  set request_id = v_request_id
  where user_id = v_user_id and idempotency_key = p_idempotency_key;

  return v_request_id;
end;
$function$;

revoke all on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) from public, anon;
grant execute on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) to authenticated;

create or replace function public.update_restaurant_order_stage_v2(
  p_restaurant_organization_id uuid,
  p_request_id uuid,
  p_status text,
  p_prep_minutes integer default null,
  p_kitchen_note text default null,
  p_reason text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_current text;
  v_next text := p_status;
  v_now timestamptz := now();
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_restaurant_organization_id, array['owner','admin','manager'])
     or not exists (
       select 1 from public.organizations
       where id = p_restaurant_organization_id and account_type = 'restaurant'
     ) then
    raise exception 'Restaurant manager access required' using errcode = '42501';
  end if;
  if v_next not in ('confirmed','preparing','ready','rejected','cancelled') then
    raise exception 'Invalid restaurant order stage';
  end if;
  if p_prep_minutes is not null and p_prep_minutes not between 5 and 240 then
    raise exception 'Preparation time must be between 5 and 240 minutes';
  end if;
  if v_next in ('rejected','cancelled') and nullif(btrim(p_reason), '') is null then
    raise exception 'A reason is required for rejection or cancellation';
  end if;
  if p_reason is not null and char_length(p_reason) > 500 then
    raise exception 'The reason is too long';
  end if;

  select op.status into v_current
  from public.restaurant_order_operations op
  join public.service_requests r on r.id = op.request_id
  where op.request_id = p_request_id
    and op.restaurant_organization_id = p_restaurant_organization_id
    and r.request_type = 'food_order'
    and r.targeted_provider_organization_id = p_restaurant_organization_id
  for update of op;
  if v_current is null then
    raise exception 'Restaurant order not found' using errcode = 'P0002';
  end if;
  if v_next = v_current then
    return v_current;
  end if;

  if not (
    (v_current = 'pending' and v_next in ('confirmed','rejected')) or
    (v_current = 'confirmed' and v_next in ('preparing','cancelled')) or
    (v_current = 'preparing' and v_next in ('ready','cancelled'))
  ) then
    raise exception 'Invalid order transition: % -> %', v_current, v_next;
  end if;

  update public.restaurant_order_operations
  set status = v_next,
      prep_minutes = coalesce(p_prep_minutes, prep_minutes),
      kitchen_note = coalesce(left(p_kitchen_note, 1000), kitchen_note),
      updated_by = (select auth.uid()),
      updated_at = v_now,
      stage_started_at = v_now,
      accepted_at = case when v_next = 'confirmed' then v_now else accepted_at end,
      preparing_at = case when v_next = 'preparing' then v_now else preparing_at end,
      ready_at = case when v_next = 'ready' then v_now else ready_at end,
      rejected_at = case when v_next = 'rejected' then v_now else rejected_at end,
      cancelled_at = case when v_next = 'cancelled' then v_now else cancelled_at end,
      rejection_reason = case when v_next = 'rejected' then left(btrim(p_reason), 500) else rejection_reason end,
      cancellation_reason = case when v_next = 'cancelled' then left(btrim(p_reason), 500) else cancellation_reason end
  where request_id = p_request_id
    and restaurant_organization_id = p_restaurant_organization_id;

  if v_next in ('rejected','cancelled') then
    update public.restaurant_menu_item_inventory i
    set quantity_on_hand = i.quantity_on_hand + reservations.quantity,
        updated_by = null,
        updated_at = v_now
    from (
      select menu_item_id, variant_name, sum(quantity)::integer as quantity
      from private.restaurant_order_inventory_reservations
      where request_id = p_request_id
      group by menu_item_id, variant_name
    ) reservations
    where i.menu_item_id = reservations.menu_item_id
      and i.restaurant_organization_id = p_restaurant_organization_id
      and i.variant_name = reservations.variant_name;

    delete from private.restaurant_order_inventory_reservations
    where request_id = p_request_id;
  elsif v_next = 'ready' then
    delete from private.restaurant_order_inventory_reservations
    where request_id = p_request_id;
  end if;

  insert into public.restaurant_order_stage_events (
    request_id, restaurant_organization_id, from_status, to_status,
    actor_user_id, reason
  ) values (
    p_request_id, p_restaurant_organization_id, v_current, v_next,
    (select auth.uid()), case when v_next in ('rejected','cancelled') then left(btrim(p_reason), 500) else null end
  );

  return v_next;
end;
$function$;

revoke all on function public.update_restaurant_order_stage_v2(uuid,uuid,text,integer,text,text) from public, anon;
grant execute on function public.update_restaurant_order_stage_v2(uuid,uuid,text,integer,text,text) to authenticated;

create or replace function public.customer_cancel_pending_food_order(
  p_request_id uuid,
  p_reason text default 'Customer cancelled before restaurant acceptance'
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_restaurant_organization_id uuid;
  v_current text;
  v_now timestamptz := now();
  v_reason text := left(coalesce(nullif(btrim(p_reason), ''), 'Customer cancelled before restaurant acceptance'), 500);
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select op.restaurant_organization_id, op.status
    into v_restaurant_organization_id, v_current
  from public.restaurant_order_operations op
  join public.service_requests r on r.id = op.request_id
  where op.request_id = p_request_id
    and r.request_type = 'food_order'
    and r.created_by = v_user_id
    and r.status = 'open'
  for update of op, r;

  if v_restaurant_organization_id is null then
    raise exception 'Food order not found' using errcode = 'P0002';
  end if;
  if v_current <> 'pending' then
    raise exception 'A food order can only be cancelled by the customer before restaurant acceptance';
  end if;

  update public.restaurant_order_operations
  set status = 'cancelled',
      cancellation_reason = v_reason,
      cancelled_at = v_now,
      stage_started_at = v_now,
      updated_at = v_now,
      updated_by = v_user_id
  where request_id = p_request_id
    and restaurant_organization_id = v_restaurant_organization_id;

  update public.restaurant_menu_item_inventory i
  set quantity_on_hand = i.quantity_on_hand + reservations.quantity,
      updated_by = null,
      updated_at = v_now
  from (
    select menu_item_id, variant_name, sum(quantity)::integer as quantity
    from private.restaurant_order_inventory_reservations
    where request_id = p_request_id
    group by menu_item_id, variant_name
  ) reservations
  where i.menu_item_id = reservations.menu_item_id
    and i.restaurant_organization_id = v_restaurant_organization_id
    and i.variant_name = reservations.variant_name;

  delete from private.restaurant_order_inventory_reservations
  where request_id = p_request_id;

  update public.service_requests
  set status = 'cancelled', updated_at = v_now
  where id = p_request_id and created_by = v_user_id and status = 'open';

  insert into public.restaurant_order_stage_events (
    request_id, restaurant_organization_id, from_status, to_status, actor_user_id, reason
  ) values (
    p_request_id, v_restaurant_organization_id, 'pending', 'cancelled', v_user_id, v_reason
  );

  return true;
end;
$function$;

revoke all on function public.customer_cancel_pending_food_order(uuid,text) from public, anon;
grant execute on function public.customer_cancel_pending_food_order(uuid,text) to authenticated;

create or replace function public.list_restaurant_orders_v2(
  p_restaurant_organization_id uuid,
  p_limit integer default 80
)
returns table (
  request_id uuid,
  request_title text,
  request_details text,
  request_city text,
  request_created_at timestamptz,
  request_status text,
  order_status text,
  prep_minutes integer,
  kitchen_note text,
  food_total numeric,
  items jsonb,
  kitchen_updated_at timestamptz,
  accepted_at timestamptz,
  preparing_at timestamptz,
  ready_at timestamptz,
  rejection_reason text,
  cancellation_reason text,
  dropoff_city text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_restaurant_organization_id, array['owner','admin','manager'])
     or not exists (
       select 1 from public.organizations
       where id = p_restaurant_organization_id and account_type = 'restaurant'
     ) then
    raise exception 'Restaurant manager access required' using errcode = '42501';
  end if;

  return query
  select r.id, r.title, r.details, r.city, r.created_at, r.status,
    coalesce(op.status, 'pending'),
    coalesce(op.prep_minutes, 20),
    coalesce(op.kitchen_note, ''),
    coalesce(lines.total, 0)::numeric,
    coalesce(lines.items, '[]'::jsonb),
    op.stage_started_at, op.accepted_at, op.preparing_at, op.ready_at,
    op.rejection_reason, op.cancellation_reason, h.dropoff_city
  from public.service_requests r
  left join public.restaurant_order_operations op
    on op.request_id = r.id and op.restaurant_organization_id = p_restaurant_organization_id
  left join public.delivery_handoff_details h on h.request_id = r.id
  left join lateral (
    select sum(i.line_total_egp)::numeric as total,
      jsonb_agg(jsonb_build_object(
        'name', i.item_name, 'variant', i.variant_name, 'quantity', i.quantity,
        'unit_price', i.unit_price_egp, 'extras', i.extras_total_egp,
        'line_total', i.line_total_egp, 'addons', i.addons
      ) order by i.created_at) as items
    from public.restaurant_order_items i
    where i.request_id = r.id
      and i.restaurant_organization_id = p_restaurant_organization_id
  ) lines on true
  where r.request_type = 'food_order'
    and r.targeted_provider_organization_id = p_restaurant_organization_id
    and exists (
      select 1 from public.restaurant_order_items i
      where i.request_id = r.id
        and i.restaurant_organization_id = p_restaurant_organization_id
    )
  order by r.created_at desc
  limit greatest(1, least(coalesce(p_limit, 80), 200));
end;
$function$;

revoke all on function public.list_restaurant_orders_v2(uuid,integer) from public, anon;
grant execute on function public.list_restaurant_orders_v2(uuid,integer) to authenticated;

-- Customer progress must not depend on a separately-created offer row:
-- the atomic checkout creates the order, items, handoff and restaurant workflow
-- in one transaction. The restaurant's acceptance is represented by the stage.
create or replace function public.list_customer_food_order_progress(p_request_ids uuid[])
returns table (
  request_id uuid,
  restaurant_organization_id uuid,
  restaurant_name text,
  restaurant_status text,
  prep_minutes integer,
  kitchen_updated_at timestamptz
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
  select r.id, o.id, o.name,
    coalesce(op.status, 'pending'),
    coalesce(op.prep_minutes, 20),
    op.stage_started_at
  from public.service_requests r
  join public.organizations o
    on o.id = r.targeted_provider_organization_id and o.account_type = 'restaurant'
  left join public.restaurant_order_operations op
    on op.request_id = r.id and op.restaurant_organization_id = o.id
  where r.id = any(coalesce(p_request_ids, '{}'::uuid[]))
    and r.request_type = 'food_order'
    and r.created_by = (select auth.uid());
end;
$function$;

revoke all on function public.list_customer_food_order_progress(uuid[]) from public, anon;
grant execute on function public.list_customer_food_order_progress(uuid[]) to authenticated;

-- Keep the customer's delivery progress visible from the atomic order record;
-- it must not depend on a separate accepted-offer row.
create or replace function private.list_customer_food_order_delivery_progress_impl(p_request_ids uuid[])
returns table (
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
    coalesce(op.status, 'pending'),
    coalesce(op.prep_minutes, 20), op.stage_started_at,
    case
      when d.id is null then 'not_created'
      when d.status = 'completed' then 'delivered'
      when d.status = 'cancelled' then 'cancelled'
      when pa.status is not null then pa.status
      when ca.status is not null then ca.status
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
    coalesce(pa.display_name, pa.full_name, ca.display_name, ca.full_name),
    greatest(
      coalesce(d.updated_at, '-infinity'::timestamptz),
      coalesce(pa.assignment_updated_at, '-infinity'::timestamptz),
      coalesce(ca.assignment_updated_at, '-infinity'::timestamptz),
      coalesce(op.stage_started_at, '-infinity'::timestamptz)
    )
  from owned_food_orders f
  join public.organizations o
    on o.id = f.targeted_provider_organization_id and o.account_type = 'restaurant'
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

-- Cloud-backed customer addresses: account-scoped, bounded and RLS protected.
create table if not exists public.customer_delivery_addresses (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  label text not null,
  contact_name text not null,
  contact_phone text not null,
  city text not null,
  address_line text not null,
  building_number text not null,
  floor text not null default '',
  latitude double precision not null,
  longitude double precision not null,
  is_default boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint customer_delivery_addresses_label_check check (char_length(btrim(label)) between 1 and 40),
  constraint customer_delivery_addresses_contact_check check (char_length(btrim(contact_name)) between 2 and 120),
  constraint customer_delivery_addresses_phone_check check (length(regexp_replace(contact_phone, '[^0-9]', '', 'g')) between 8 and 15),
  constraint customer_delivery_addresses_city_check check (char_length(btrim(city)) between 1 and 120),
  constraint customer_delivery_addresses_address_check check (char_length(btrim(address_line)) between 1 and 300),
  constraint customer_delivery_addresses_building_check check (char_length(btrim(building_number)) between 1 and 40),
  constraint customer_delivery_addresses_latitude_check check (latitude between -90 and 90),
  constraint customer_delivery_addresses_longitude_check check (longitude between -180 and 180)
);

create unique index if not exists customer_delivery_addresses_user_label_uidx
  on public.customer_delivery_addresses(user_id, lower(label));
create unique index if not exists customer_delivery_addresses_one_default_uidx
  on public.customer_delivery_addresses(user_id) where is_default;
create index if not exists customer_delivery_addresses_user_recent_idx
  on public.customer_delivery_addresses(user_id, updated_at desc);

drop trigger if exists customer_delivery_addresses_set_updated_at on public.customer_delivery_addresses;
create trigger customer_delivery_addresses_set_updated_at
before update on public.customer_delivery_addresses
for each row execute function public.set_updated_at();

alter table public.customer_delivery_addresses enable row level security;
drop policy if exists customer_delivery_addresses_owner_read on public.customer_delivery_addresses;
create policy customer_delivery_addresses_owner_read
on public.customer_delivery_addresses for select to authenticated
using (user_id = (select auth.uid()));

revoke all on table public.customer_delivery_addresses from anon, authenticated;
grant select on table public.customer_delivery_addresses to authenticated;

create or replace function public.save_customer_delivery_address(
  p_address_id uuid,
  p_label text,
  p_contact_name text,
  p_contact_phone text,
  p_city text,
  p_address_line text,
  p_building_number text,
  p_floor text,
  p_latitude double precision,
  p_longitude double precision,
  p_is_default boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_id uuid;
  v_count integer;
  v_make_default boolean;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if nullif(btrim(p_label), '') is null or char_length(btrim(p_label)) > 40
     or nullif(btrim(p_contact_name), '') is null
     or length(regexp_replace(coalesce(p_contact_phone, ''), '[^0-9]', '', 'g')) not between 8 and 15
     or nullif(btrim(p_city), '') is null
     or nullif(btrim(p_address_line), '') is null
     or nullif(btrim(p_building_number), '') is null
     or p_latitude is null or p_latitude not between -90 and 90
     or p_longitude is null or p_longitude not between -180 and 180 then
    raise exception 'Complete and validate all required address fields';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_user_id::text, 0));
  select count(*) into v_count
  from public.customer_delivery_addresses a where a.user_id = v_user_id;

  if p_address_id is null then
    if v_count >= 8 then
      raise exception 'A maximum of eight saved addresses is allowed';
    end if;
    v_make_default := coalesce(p_is_default, false) or v_count = 0;
    if v_make_default then
      update public.customer_delivery_addresses set is_default = false where user_id = v_user_id;
    end if;
    insert into public.customer_delivery_addresses (
      user_id, label, contact_name, contact_phone, city, address_line,
      building_number, floor, latitude, longitude, is_default
    ) values (
      v_user_id, btrim(p_label), btrim(p_contact_name), btrim(p_contact_phone),
      btrim(p_city), btrim(p_address_line), btrim(p_building_number),
      left(btrim(coalesce(p_floor, '')), 40), p_latitude, p_longitude, v_make_default
    ) returning id into v_id;
    return v_id;
  end if;

  perform 1 from public.customer_delivery_addresses a
  where a.id = p_address_id and a.user_id = v_user_id
  for update;
  if not found then
    raise exception 'Saved address not found' using errcode = '42501';
  end if;

  v_make_default := coalesce(p_is_default, false);
  if v_make_default then
    update public.customer_delivery_addresses set is_default = false
    where user_id = v_user_id and id <> p_address_id;
  elsif not exists (
    select 1 from public.customer_delivery_addresses a
    where a.user_id = v_user_id and a.is_default and a.id <> p_address_id
  ) then
    v_make_default := true;
  end if;

  update public.customer_delivery_addresses
  set label = btrim(p_label),
      contact_name = btrim(p_contact_name),
      contact_phone = btrim(p_contact_phone),
      city = btrim(p_city),
      address_line = btrim(p_address_line),
      building_number = btrim(p_building_number),
      floor = left(btrim(coalesce(p_floor, '')), 40),
      latitude = p_latitude,
      longitude = p_longitude,
      is_default = v_make_default,
      updated_at = now()
  where id = p_address_id and user_id = v_user_id
  returning id into v_id;
  return v_id;
end;
$function$;

revoke all on function public.save_customer_delivery_address(uuid,text,text,text,text,text,text,text,double precision,double precision,boolean) from public, anon;
grant execute on function public.save_customer_delivery_address(uuid,text,text,text,text,text,text,text,double precision,double precision,boolean) to authenticated;

create or replace function public.delete_customer_delivery_address(p_address_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_was_default boolean;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(v_user_id::text, 0));
  select a.is_default into v_was_default
  from public.customer_delivery_addresses a
  where a.id = p_address_id and a.user_id = v_user_id
  for update;
  if not found then
    return false;
  end if;
  delete from public.customer_delivery_addresses
  where id = p_address_id and user_id = v_user_id;
  if v_was_default then
    update public.customer_delivery_addresses
    set is_default = true
    where id = (
      select a.id from public.customer_delivery_addresses a
      where a.user_id = v_user_id
      order by a.updated_at desc, a.created_at desc
      limit 1
    );
  end if;
  return true;
end;
$function$;

revoke all on function public.delete_customer_delivery_address(uuid) from public, anon;
grant execute on function public.delete_customer_delivery_address(uuid) to authenticated;

-- Realtime stage events allow the restaurant and customer clients to subscribe
-- to authoritative state transitions instead of polling guessed UI state.
do $publication$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'restaurant_order_stage_events'
    ) then
      alter publication supabase_realtime add table public.restaurant_order_stage_events;
    end if;
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'restaurant_order_operations'
    ) then
      alter publication supabase_realtime add table public.restaurant_order_operations;
    end if;
  end if;
end;
$publication$;

commit;

       or (v_item ? 'addons' and jsonb_typeof(v_item->'addons') is distinct from 'array') then
      raise exception 'Invalid food order item payload';
    end if;

    v_menu_item_id := (v_item->>'menu_item_id')::uuid;
    v_quantity := (v_item->>'quantity')::integer;
    v_variant_name := left(btrim(coalesce(v_item->>'variant_name', 'السعر الأساسي')), 120);
    select * into v_menu
    from public.restaurant_menu_items m
    where m.id = v_menu_item_id
      and m.organization_id = p_restaurant_organization_id
      and m.is_available = true
    for share;
    if not found then
      raise exception 'A selected menu item is no longer available';
    end if;

    if jsonb_typeof(coalesce(v_menu.price_options, '[]'::jsonb)) is distinct from 'array' then
      raise exception 'Restaurant price options are misconfigured';
    end if;
    if jsonb_array_length(coalesce(v_menu.price_options, '[]'::jsonb)) > 0 then
      select (option_row->>'price')::numeric(12,2)
        into v_unit_price
      from jsonb_array_elements(v_menu.price_options) option_row
      where option_row->>'name' = v_variant_name
        and jsonb_typeof(option_row->'price') = 'number'
      limit 1;
      if v_unit_price is null then
        raise exception 'A selected size or price option is no longer available';
      end if;
    else
      if v_variant_name <> 'السعر الأساسي' then
        raise exception 'The selected price option is not valid for this item';
      end if;
      v_unit_price := round(v_menu.price_egp, 2);
    end if;
    if v_unit_price < 0 then
      raise exception 'Invalid menu item price';
    end if;

    v_addon_names := array[]::text[];
    v_extras_total := 0;
    for v_addon in select value from jsonb_array_elements(coalesce(v_item->'addons', '[]'::jsonb))
    loop
      if jsonb_typeof(v_addon) is distinct from 'string' then
        raise exception 'Invalid add-on selection';
      end if;
      if nullif(btrim(v_addon #>> '{}'), '') is null
         or btrim(v_addon #>> '{}') = any(v_addon_names) then
        raise exception 'Duplicate or empty add-on selection';
      end if;
      v_addon_names := array_append(v_addon_names, btrim(v_addon #>> '{}'));
      select coalesce((case
        when jsonb_typeof(menu_addon) = 'object' then menu_addon->>'price'
        else '0'
      end)::numeric(12,2), 0)
        into v_addon_price
      from jsonb_array_elements(coalesce(v_menu.addons, '[]'::jsonb)) menu_addon
      where case
        when jsonb_typeof(menu_addon) = 'string' then menu_addon #>> '{}'
        else menu_addon->>'name'
      end = btrim(v_addon #>> '{}')
      limit 1;
      if not found then
        raise exception 'A selected add-on is no longer available';
      end if;
      if v_addon_price < 0 then
        raise exception 'Invalid add-on price';
      end if;
      v_extras_total := v_extras_total + v_addon_price;
    end loop;

    select * into v_inventory
    from public.restaurant_menu_item_inventory i
    where i.menu_item_id = v_menu_item_id
      and i.restaurant_organization_id = p_restaurant_organization_id
      and i.variant_name = v_variant_name
    for update;
    if found then
      if not v_inventory.is_available then
        raise exception 'A selected item size is currently unavailable';
      end if;
      if v_inventory.track_inventory then
        if v_inventory.quantity_on_hand < v_quantity then
          raise exception 'Insufficient stock for %', v_menu.name;
        end if;
        update public.restaurant_menu_item_inventory
        set quantity_on_hand = quantity_on_hand - v_quantity,
            updated_by = null,
            updated_at = now()
        where menu_item_id = v_menu_item_id
          and variant_name = v_variant_name;
        insert into private.restaurant_order_inventory_reservations (
          request_id, menu_item_id, restaurant_organization_id, variant_name, quantity
        ) values (
          v_request_id, v_menu_item_id, p_restaurant_organization_id, v_variant_name, v_quantity
        );
      end if;
    end if;

    v_line_total := round((v_unit_price + v_extras_total) * v_quantity, 2);
    insert into public.restaurant_order_items (
      request_id, restaurant_organization_id, menu_item_id,
      item_name, variant_name, quantity, unit_price_egp,
      addons, extras_total_egp, line_total_egp
    ) values (
      v_request_id, p_restaurant_organization_id, v_menu_item_id,
      v_menu.name, v_variant_name, v_quantity, v_unit_price,
      to_jsonb(v_addon_names), v_extras_total, v_line_total
    );
  end loop;

  insert into public.restaurant_order_operations (
    request_id, restaurant_organization_id, status, prep_minutes,
    kitchen_note, updated_by, stage_started_at
  ) values (
    v_request_id, p_restaurant_organization_id, 'pending', 20,
    '', null, now()
  );

  insert into public.restaurant_order_stage_events (
    request_id, restaurant_organization_id, from_status, to_status, actor_user_id
  ) values (v_request_id, p_restaurant_organization_id, null, 'pending', v_user_id);

  update private.food_order_idempotency
  set request_id = v_request_id
  where user_id = v_user_id and idempotency_key = p_idempotency_key;

  return v_request_id;
end;
$function$;

revoke all on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) from public, anon;
grant execute on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) to authenticated;

create or replace function public.update_restaurant_order_stage_v2(
  p_restaurant_organization_id uuid,
  p_request_id uuid,
  p_status text,
  p_prep_minutes integer default null,
  p_kitchen_note text default null,
  p_reason text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_current text;
  v_next text := p_status;
  v_now timestamptz := now();
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_restaurant_organization_id, array['owner','admin','manager'])
     or not exists (
       select 1 from public.organizations
       where id = p_restaurant_organization_id and account_type = 'restaurant'
     ) then
    raise exception 'Restaurant manager access required' using errcode = '42501';
  end if;
  if v_next not in ('confirmed','preparing','ready','rejected','cancelled') then
    raise exception 'Invalid restaurant order stage';
  end if;
  if p_prep_minutes is not null and p_prep_minutes not between 5 and 240 then
    raise exception 'Preparation time must be between 5 and 240 minutes';
  end if;
  if v_next in ('rejected','cancelled') and nullif(btrim(p_reason), '') is null then
    raise exception 'A reason is required for rejection or cancellation';
  end if;
  if p_reason is not null and char_length(p_reason) > 500 then
    raise exception 'The reason is too long';
  end if;

  select op.status into v_current
  from public.restaurant_order_operations op
  join public.service_requests r on r.id = op.request_id
  where op.request_id = p_request_id
    and op.restaurant_organization_id = p_restaurant_organization_id
    and r.request_type = 'food_order'
    and r.targeted_provider_organization_id = p_restaurant_organization_id
  for update of op;
  if v_current is null then
    raise exception 'Restaurant order not found' using errcode = 'P0002';
  end if;
  if v_next = v_current then
    return v_current;
  end if;

  if not (
    (v_current = 'pending' and v_next in ('confirmed','rejected')) or
    (v_current = 'confirmed' and v_next in ('preparing','cancelled')) or
    (v_current = 'preparing' and v_next in ('ready','cancelled'))
  ) then
    raise exception 'Invalid order transition: % -> %', v_current, v_next;
  end if;

  update public.restaurant_order_operations
  set status = v_next,
      prep_minutes = coalesce(p_prep_minutes, prep_minutes),
      kitchen_note = coalesce(left(p_kitchen_note, 1000), kitchen_note),
      updated_by = (select auth.uid()),
      updated_at = v_now,
      stage_started_at = v_now,
      accepted_at = case when v_next = 'confirmed' then v_now else accepted_at end,
      preparing_at = case when v_next = 'preparing' then v_now else preparing_at end,
      ready_at = case when v_next = 'ready' then v_now else ready_at end,
      rejected_at = case when v_next = 'rejected' then v_now else rejected_at end,
      cancelled_at = case when v_next = 'cancelled' then v_now else cancelled_at end,
      rejection_reason = case when v_next = 'rejected' then left(btrim(p_reason), 500) else rejection_reason end,
      cancellation_reason = case when v_next = 'cancelled' then left(btrim(p_reason), 500) else cancellation_reason end
  where request_id = p_request_id
    and restaurant_organization_id = p_restaurant_organization_id;

  if v_next in ('rejected','cancelled') then
    update public.restaurant_menu_item_inventory i
    set quantity_on_hand = i.quantity_on_hand + reservations.quantity,
        updated_by = null,
        updated_at = v_now
    from (
      select menu_item_id, variant_name, sum(quantity)::integer as quantity
      from private.restaurant_order_inventory_reservations
      where request_id = p_request_id
      group by menu_item_id, variant_name
    ) reservations
    where i.menu_item_id = reservations.menu_item_id
      and i.restaurant_organization_id = p_restaurant_organization_id
      and i.variant_name = reservations.variant_name;

    delete from private.restaurant_order_inventory_reservations
    where request_id = p_request_id;
  elsif v_next = 'ready' then
    delete from private.restaurant_order_inventory_reservations
    where request_id = p_request_id;
  end if;

  insert into public.restaurant_order_stage_events (
    request_id, restaurant_organization_id, from_status, to_status,
    actor_user_id, reason
  ) values (
    p_request_id, p_restaurant_organization_id, v_current, v_next,
    (select auth.uid()), case when v_next in ('rejected','cancelled') then left(btrim(p_reason), 500) else null end
  );

  return v_next;
end;
$function$;

revoke all on function public.update_restaurant_order_stage_v2(uuid,uuid,text,integer,text,text) from public, anon;
grant execute on function public.update_restaurant_order_stage_v2(uuid,uuid,text,integer,text,text) to authenticated;

create or replace function public.customer_cancel_pending_food_order(
  p_request_id uuid,
  p_reason text default 'Customer cancelled before restaurant acceptance'
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_restaurant_organization_id uuid;
  v_current text;
  v_now timestamptz := now();
  v_reason text := left(coalesce(nullif(btrim(p_reason), ''), 'Customer cancelled before restaurant acceptance'), 500);
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select op.restaurant_organization_id, op.status
    into v_restaurant_organization_id, v_current
  from public.restaurant_order_operations op
  join public.service_requests r on r.id = op.request_id
  where op.request_id = p_request_id
    and r.request_type = 'food_order'
    and r.created_by = v_user_id
    and r.status = 'open'
  for update of op, r;

  if v_restaurant_organization_id is null then
    raise exception 'Food order not found' using errcode = 'P0002';
  end if;
  if v_current <> 'pending' then
    raise exception 'A food order can only be cancelled by the customer before restaurant acceptance';
  end if;

  update public.restaurant_order_operations
  set status = 'cancelled',
      cancellation_reason = v_reason,
      cancelled_at = v_now,
      stage_started_at = v_now,
      updated_at = v_now,
      updated_by = v_user_id
  where request_id = p_request_id
    and restaurant_organization_id = v_restaurant_organization_id;

  update public.restaurant_menu_item_inventory i
  set quantity_on_hand = i.quantity_on_hand + reservations.quantity,
      updated_by = null,
      updated_at = v_now
  from (
    select menu_item_id, variant_name, sum(quantity)::integer as quantity
    from private.restaurant_order_inventory_reservations
    where request_id = p_request_id
    group by menu_item_id, variant_name
  ) reservations
  where i.menu_item_id = reservations.menu_item_id
    and i.restaurant_organization_id = v_restaurant_organization_id
    and i.variant_name = reservations.variant_name;

  delete from private.restaurant_order_inventory_reservations
  where request_id = p_request_id;

  update public.service_requests
  set status = 'cancelled', updated_at = v_now
  where id = p_request_id and created_by = v_user_id and status = 'open';

  insert into public.restaurant_order_stage_events (
    request_id, restaurant_organization_id, from_status, to_status, actor_user_id, reason
  ) values (
    p_request_id, v_restaurant_organization_id, 'pending', 'cancelled', v_user_id, v_reason
  );

  return true;
end;
$function$;

revoke all on function public.customer_cancel_pending_food_order(uuid,text) from public, anon;
grant execute on function public.customer_cancel_pending_food_order(uuid,text) to authenticated;

create or replace function public.list_restaurant_orders_v2(
  p_restaurant_organization_id uuid,
  p_limit integer default 80
)
returns table (
  request_id uuid,
  request_title text,
  request_details text,
  request_city text,
  request_created_at timestamptz,
  request_status text,
  order_status text,
  prep_minutes integer,
  kitchen_note text,
  food_total numeric,
  items jsonb,
  kitchen_updated_at timestamptz,
  accepted_at timestamptz,
  preparing_at timestamptz,
  ready_at timestamptz,
  rejection_reason text,
  cancellation_reason text,
  dropoff_city text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_restaurant_organization_id, array['owner','admin','manager'])
     or not exists (
       select 1 from public.organizations
       where id = p_restaurant_organization_id and account_type = 'restaurant'
     ) then
    raise exception 'Restaurant manager access required' using errcode = '42501';
  end if;

  return query
  select r.id, r.title, r.details, r.city, r.created_at, r.status,
    coalesce(op.status, 'pending'),
    coalesce(op.prep_minutes, 20),
    coalesce(op.kitchen_note, ''),
    coalesce(lines.total, 0)::numeric,
    coalesce(lines.items, '[]'::jsonb),
    op.stage_started_at, op.accepted_at, op.preparing_at, op.ready_at,
    op.rejection_reason, op.cancellation_reason, h.dropoff_city
  from public.service_requests r
  left join public.restaurant_order_operations op
    on op.request_id = r.id and op.restaurant_organization_id = p_restaurant_organization_id
  left join public.delivery_handoff_details h on h.request_id = r.id
  left join lateral (
    select sum(i.line_total_egp)::numeric as total,
      jsonb_agg(jsonb_build_object(
        'name', i.item_name, 'variant', i.variant_name, 'quantity', i.quantity,
        'unit_price', i.unit_price_egp, 'extras', i.extras_total_egp,
        'line_total', i.line_total_egp, 'addons', i.addons
      ) order by i.created_at) as items
    from public.restaurant_order_items i
    where i.request_id = r.id
      and i.restaurant_organization_id = p_restaurant_organization_id
  ) lines on true
  where r.request_type = 'food_order'
    and r.targeted_provider_organization_id = p_restaurant_organization_id
    and exists (
      select 1 from public.restaurant_order_items i
      where i.request_id = r.id
        and i.restaurant_organization_id = p_restaurant_organization_id
    )
  order by r.created_at desc
  limit greatest(1, least(coalesce(p_limit, 80), 200));
end;
$function$;

revoke all on function public.list_restaurant_orders_v2(uuid,integer) from public, anon;
grant execute on function public.list_restaurant_orders_v2(uuid,integer) to authenticated;

-- Customer progress must not depend on a separately-created offer row:
-- the atomic checkout creates the order, items, handoff and restaurant workflow
-- in one transaction. The restaurant's acceptance is represented by the stage.
create or replace function public.list_customer_food_order_progress(p_request_ids uuid[])
returns table (
  request_id uuid,
  restaurant_organization_id uuid,
  restaurant_name text,
  restaurant_status text,
  prep_minutes integer,
  kitchen_updated_at timestamptz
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
  select r.id, o.id, o.name,
    coalesce(op.status, 'pending'),
    coalesce(op.prep_minutes, 20),
    op.stage_started_at
  from public.service_requests r
  join public.organizations o
    on o.id = r.targeted_provider_organization_id and o.account_type = 'restaurant'
  left join public.restaurant_order_operations op
    on op.request_id = r.id and op.restaurant_organization_id = o.id
  where r.id = any(coalesce(p_request_ids, '{}'::uuid[]))
    and r.request_type = 'food_order'
    and r.created_by = (select auth.uid());
end;
$function$;

revoke all on function public.list_customer_food_order_progress(uuid[]) from public, anon;
grant execute on function public.list_customer_food_order_progress(uuid[]) to authenticated;

-- Keep the customer's delivery progress visible from the atomic order record;
-- it must not depend on a separate accepted-offer row.
create or replace function private.list_customer_food_order_delivery_progress_impl(p_request_ids uuid[])
returns table (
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
    coalesce(op.status, 'pending'),
    coalesce(op.prep_minutes, 20), op.stage_started_at,
    case
      when d.id is null then 'not_created'
      when d.status = 'completed' then 'delivered'
      when d.status = 'cancelled' then 'cancelled'
      when pa.status is not null then pa.status
      when ca.status is not null then ca.status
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
    coalesce(pa.display_name, pa.full_name, ca.display_name, ca.full_name),
    greatest(
      coalesce(d.updated_at, '-infinity'::timestamptz),
      coalesce(pa.assignment_updated_at, '-infinity'::timestamptz),
      coalesce(ca.assignment_updated_at, '-infinity'::timestamptz),
      coalesce(op.stage_started_at, '-infinity'::timestamptz)
    )
  from owned_food_orders f
  join public.organizations o
    on o.id = f.targeted_provider_organization_id and o.account_type = 'restaurant'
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

-- Cloud-backed customer addresses: account-scoped, bounded and RLS protected.
create table if not exists public.customer_delivery_addresses (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  label text not null,
  contact_name text not null,
  contact_phone text not null,
  city text not null,
  address_line text not null,
  building_number text not null,
  floor text not null default '',
  latitude double precision not null,
  longitude double precision not null,
  is_default boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint customer_delivery_addresses_label_check check (char_length(btrim(label)) between 1 and 40),
  constraint customer_delivery_addresses_contact_check check (char_length(btrim(contact_name)) between 2 and 120),
  constraint customer_delivery_addresses_phone_check check (length(regexp_replace(contact_phone, '[^0-9]', '', 'g')) between 8 and 15),
  constraint customer_delivery_addresses_city_check check (char_length(btrim(city)) between 1 and 120),
  constraint customer_delivery_addresses_address_check check (char_length(btrim(address_line)) between 1 and 300),
  constraint customer_delivery_addresses_building_check check (char_length(btrim(building_number)) between 1 and 40),
  constraint customer_delivery_addresses_latitude_check check (latitude between -90 and 90),
  constraint customer_delivery_addresses_longitude_check check (longitude between -180 and 180)
);

create unique index if not exists customer_delivery_addresses_user_label_uidx
  on public.customer_delivery_addresses(user_id, lower(label));
create unique index if not exists customer_delivery_addresses_one_default_uidx
  on public.customer_delivery_addresses(user_id) where is_default;
create index if not exists customer_delivery_addresses_user_recent_idx
  on public.customer_delivery_addresses(user_id, updated_at desc);

drop trigger if exists customer_delivery_addresses_set_updated_at on public.customer_delivery_addresses;
create trigger customer_delivery_addresses_set_updated_at
before update on public.customer_delivery_addresses
for each row execute function public.set_updated_at();

alter table public.customer_delivery_addresses enable row level security;
drop policy if exists customer_delivery_addresses_owner_read on public.customer_delivery_addresses;
create policy customer_delivery_addresses_owner_read
on public.customer_delivery_addresses for select to authenticated
using (user_id = (select auth.uid()));

revoke all on table public.customer_delivery_addresses from anon, authenticated;
grant select on table public.customer_delivery_addresses to authenticated;

create or replace function public.save_customer_delivery_address(
  p_address_id uuid,
  p_label text,
  p_contact_name text,
  p_contact_phone text,
  p_city text,
  p_address_line text,
  p_building_number text,
  p_floor text,
  p_latitude double precision,
  p_longitude double precision,
  p_is_default boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_id uuid;
  v_count integer;
  v_make_default boolean;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if nullif(btrim(p_label), '') is null or char_length(btrim(p_label)) > 40
     or nullif(btrim(p_contact_name), '') is null
     or length(regexp_replace(coalesce(p_contact_phone, ''), '[^0-9]', '', 'g')) not between 8 and 15
     or nullif(btrim(p_city), '') is null
     or nullif(btrim(p_address_line), '') is null
     or nullif(btrim(p_building_number), '') is null
     or p_latitude is null or p_latitude not between -90 and 90
     or p_longitude is null or p_longitude not between -180 and 180 then
    raise exception 'Complete and validate all required address fields';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_user_id::text, 0));
  select count(*) into v_count
  from public.customer_delivery_addresses a where a.user_id = v_user_id;

  if p_address_id is null then
    if v_count >= 8 then
      raise exception 'A maximum of eight saved addresses is allowed';
    end if;
    v_make_default := coalesce(p_is_default, false) or v_count = 0;
    if v_make_default then
      update public.customer_delivery_addresses set is_default = false where user_id = v_user_id;
    end if;
    insert into public.customer_delivery_addresses (
      user_id, label, contact_name, contact_phone, city, address_line,
      building_number, floor, latitude, longitude, is_default
    ) values (
      v_user_id, btrim(p_label), btrim(p_contact_name), btrim(p_contact_phone),
      btrim(p_city), btrim(p_address_line), btrim(p_building_number),
      left(btrim(coalesce(p_floor, '')), 40), p_latitude, p_longitude, v_make_default
    ) returning id into v_id;
    return v_id;
  end if;

  perform 1 from public.customer_delivery_addresses a
  where a.id = p_address_id and a.user_id = v_user_id
  for update;
  if not found then
    raise exception 'Saved address not found' using errcode = '42501';
  end if;

  v_make_default := coalesce(p_is_default, false);
  if v_make_default then
    update public.customer_delivery_addresses set is_default = false
    where user_id = v_user_id and id <> p_address_id;
  elsif not exists (
    select 1 from public.customer_delivery_addresses a
    where a.user_id = v_user_id and a.is_default and a.id <> p_address_id
  ) then
    v_make_default := true;
  end if;

  update public.customer_delivery_addresses
  set label = btrim(p_label),
      contact_name = btrim(p_contact_name),
      contact_phone = btrim(p_contact_phone),
      city = btrim(p_city),
      address_line = btrim(p_address_line),
      building_number = btrim(p_building_number),
      floor = left(btrim(coalesce(p_floor, '')), 40),
      latitude = p_latitude,
      longitude = p_longitude,
      is_default = v_make_default,
      updated_at = now()
  where id = p_address_id and user_id = v_user_id
  returning id into v_id;
  return v_id;
end;
$function$;

revoke all on function public.save_customer_delivery_address(uuid,text,text,text,text,text,text,text,double precision,double precision,boolean) from public, anon;
grant execute on function public.save_customer_delivery_address(uuid,text,text,text,text,text,text,text,double precision,double precision,boolean) to authenticated;

create or replace function public.delete_customer_delivery_address(p_address_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_was_default boolean;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(v_user_id::text, 0));
  select a.is_default into v_was_default
  from public.customer_delivery_addresses a
  where a.id = p_address_id and a.user_id = v_user_id
  for update;
  if not found then
    return false;
  end if;
  delete from public.customer_delivery_addresses
  where id = p_address_id and user_id = v_user_id;
  if v_was_default then
    update public.customer_delivery_addresses
    set is_default = true
    where id = (
      select a.id from public.customer_delivery_addresses a
      where a.user_id = v_user_id
      order by a.updated_at desc, a.created_at desc
      limit 1
    );
  end if;
  return true;
end;
$function$;

revoke all on function public.delete_customer_delivery_address(uuid) from public, anon;
grant execute on function public.delete_customer_delivery_address(uuid) to authenticated;

-- Realtime stage events allow the restaurant and customer clients to subscribe
-- to authoritative state transitions instead of polling guessed UI state.
do $publication$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'restaurant_order_stage_events'
    ) then
      alter publication supabase_realtime add table public.restaurant_order_stage_events;
    end if;
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'restaurant_order_operations'
    ) then
      alter publication supabase_realtime add table public.restaurant_order_operations;
    end if;
  end if;
end;
$publication$;

commit;
