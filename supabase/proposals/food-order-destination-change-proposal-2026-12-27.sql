-- PROPOSAL ONLY. Do not apply to production or move into supabase/migrations.
-- Destination changes for food orders. Depends on the schema/functions in
-- food-order-atomic-v3-delivery-quote-proposal-2026-12-27.sql.
-- The original delivery-fee snapshot remains immutable; accepted changes are
-- appended here and become the latest destination/fee authority for the order.

begin;

create table if not exists public.restaurant_order_destination_change_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.service_requests(id) on delete restrict,
  customer_user_id uuid not null references auth.users(id) on delete restrict,
  idempotency_key uuid not null,
  payload_hash bytea not null,
  original_quote_id uuid not null references public.restaurant_delivery_quotes(id) on delete restrict,
  proposed_quote_id uuid not null unique references public.restaurant_delivery_quotes(id) on delete restrict,
  previous_address text not null,
  accepted_address text not null,
  previous_latitude double precision not null,
  previous_longitude double precision not null,
  accepted_latitude double precision not null,
  accepted_longitude double precision not null,
  previous_distance_meters bigint not null check (previous_distance_meters > 0),
  accepted_distance_meters bigint not null check (accepted_distance_meters > 0),
  previous_delivery_fee_piasters bigint not null check (previous_delivery_fee_piasters >= 0),
  accepted_delivery_fee_piasters bigint not null check (accepted_delivery_fee_piasters >= 0),
  incremental_fee_piasters bigint not null check (incremental_fee_piasters >= 0),
  currency text not null default 'EGP' check (currency='EGP'),
  decision text not null default 'accepted' check (decision='accepted'),
  accepted_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique(customer_user_id,idempotency_key),
  check (incremental_fee_piasters =
    greatest(0,accepted_delivery_fee_piasters-previous_delivery_fee_piasters))
);

alter table public.restaurant_order_destination_change_events enable row level security;
revoke all on public.restaurant_order_destination_change_events from public,anon,authenticated;
grant select on public.restaurant_order_destination_change_events to service_role;

create index if not exists restaurant_order_destination_changes_request_idx
  on public.restaurant_order_destination_change_events(request_id,accepted_at desc);

create or replace function private.prevent_restaurant_order_destination_change_mutation()
returns trigger
language plpgsql
set search_path=''
as $function$
begin
  raise exception 'Destination change events are append-only';
end
$function$;

revoke all on function private.prevent_restaurant_order_destination_change_mutation() from public,anon,authenticated;
drop trigger if exists trg_prevent_restaurant_order_destination_change_mutation
  on public.restaurant_order_destination_change_events;
create trigger trg_prevent_restaurant_order_destination_change_mutation
before update or delete on public.restaurant_order_destination_change_events
for each row execute function private.prevent_restaurant_order_destination_change_mutation();

-- Read-only preview for the customer consent screen. It does not consume the quote,
-- change the destination, or create a financial entry.
create or replace function public.preview_my_food_order_destination_change(
  p_request_id uuid,
  p_new_quote_id uuid,
  p_new_address text
)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_request public.service_requests%rowtype;
  v_handoff public.delivery_handoff_details%rowtype;
  v_original public.restaurant_order_delivery_fee_snapshots%rowtype;
  v_current_change public.restaurant_order_destination_change_events%rowtype;
  v_previous_quote public.restaurant_delivery_quotes%rowtype;
  v_new_quote public.restaurant_delivery_quotes%rowtype;
  v_previous_fee bigint;
begin
  if v_actor is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if p_request_id is null or p_new_quote_id is null
     or nullif(btrim(p_new_address),'') is null
     or length(btrim(p_new_address)) not between 5 and 500 then
    raise exception 'Valid request, quote, and destination address are required' using errcode='22023';
  end if;

  select * into v_request
  from public.service_requests
  where id=p_request_id and request_type='food_order' and created_by=v_actor;
  if v_request.id is null then
    raise exception 'Food order not found for this customer' using errcode='42501';
  end if;
  select * into v_existing
  from public.restaurant_order_destination_change_events
  where customer_user_id=v_actor and idempotency_key=p_idempotency_key;
  if found then
    if v_existing.payload_hash is distinct from v_hash then
      raise exception 'Idempotency key was reused with a different destination change' using errcode='22023';
    end if;
    return jsonb_build_object(
      'success',true,'replayed',true,'event_id',v_existing.id,
      'incremental_fee_piasters',v_existing.incremental_fee_piasters,
      'accepted_delivery_fee_piasters',v_existing.accepted_delivery_fee_piasters
    );
  end if;

  if lower(coalesce(v_request.status,'')) in ('delivered','completed','cancelled','canceled') then
    raise exception 'Destination can no longer be changed for this order' using errcode='55000';
  end if;

  select * into v_handoff
  from public.delivery_handoff_details
  where request_id=p_request_id;
  if v_handoff.request_id is null then
    raise exception 'Delivery address record is missing' using errcode='55000';
  end if;

  select * into v_original
  from public.restaurant_order_delivery_fee_snapshots
  where request_id=p_request_id;
  if v_original.request_id is null then
    raise exception 'Original immutable delivery quote snapshot is missing' using errcode='55000';
  end if;

  select * into v_current_change
  from public.restaurant_order_destination_change_events
  where request_id=p_request_id
  order by accepted_at desc,id desc
  limit 1;

  if v_current_change.id is null then
    v_previous_fee:=v_original.delivery_fee_piasters;
    select * into v_previous_quote
    from public.restaurant_delivery_quotes
    where id=v_original.quote_id;
  else
    -- Compare the next route quote with the amount already approved for collection,
    -- not merely the last route quote. A cheaper subsequent route never refunds or
    -- erases a previously accepted increase; later increases are only the new excess.
    select v_original.delivery_fee_piasters + coalesce(sum(e.incremental_fee_piasters),0)
      into v_previous_fee
    from public.restaurant_order_destination_change_events e
    where e.request_id=p_request_id;
    select * into v_previous_quote
    from public.restaurant_delivery_quotes
    where id=v_current_change.proposed_quote_id;
  end if;
  if v_previous_quote.id is null then
    raise exception 'Current accepted route quote is missing' using errcode='55000';
  end if;

  select * into v_new_quote
  from public.restaurant_delivery_quotes
  where id=p_new_quote_id;

  if v_new_quote.id is null
     or v_new_quote.customer_user_id is distinct from v_actor
     or v_new_quote.restaurant_organization_id is distinct from v_original.restaurant_organization_id
     or v_new_quote.expires_at<=now()
     or v_new_quote.consumed_by_request_id is not null
     or v_new_quote.consumed_at is not null
     or v_new_quote.route_distance_meters<=0
     or v_new_quote.delivery_fee_piasters<0
     or v_new_quote.policy_version is distinct from v_previous_quote.policy_version
     or v_new_quote.pickup_location_version is distinct from v_previous_quote.pickup_location_version
     or v_new_quote.pickup_latitude is distinct from v_previous_quote.pickup_latitude
     or v_new_quote.pickup_longitude is distinct from v_previous_quote.pickup_longitude then
    raise exception 'New route quote is expired, consumed, or incompatible with the accepted order' using errcode='22023';
  end if;

  return jsonb_build_object(
    'success',true,
    'request_id',p_request_id,
    'quote_id',v_new_quote.id,
    'previous_address',v_handoff.dropoff_address,
    'proposed_address',btrim(p_new_address),
    'previous_distance_meters',v_previous_quote.route_distance_meters,
    'proposed_distance_meters',v_new_quote.route_distance_meters,
    'previous_delivery_fee_piasters',v_previous_fee,
    'proposed_delivery_fee_piasters',v_new_quote.delivery_fee_piasters,
    'incremental_fee_piasters',greatest(0,v_new_quote.delivery_fee_piasters-v_previous_fee),
    'quote_expires_at',v_new_quote.expires_at,
    'currency','EGP',
    'requires_customer_acceptance',true
  );
end
$function$;

revoke all on function public.preview_my_food_order_destination_change(uuid,uuid,text) from public,anon;
grant execute on function public.preview_my_food_order_destination_change(uuid,uuid,text) to authenticated;

create or replace function public.accept_my_food_order_destination_change(
  p_request_id uuid,
  p_new_quote_id uuid,
  p_new_address text,
  p_idempotency_key uuid
)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_request public.service_requests%rowtype;
  v_handoff public.delivery_handoff_details%rowtype;
  v_original public.restaurant_order_delivery_fee_snapshots%rowtype;
  v_current_change public.restaurant_order_destination_change_events%rowtype;
  v_new_quote public.restaurant_delivery_quotes%rowtype;
  v_previous_quote public.restaurant_delivery_quotes%rowtype;
  v_previous_fee bigint;
  v_increment bigint;
  v_payload jsonb;
  v_hash bytea;
  v_existing public.restaurant_order_destination_change_events%rowtype;
  v_rows integer;
begin
  if v_actor is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if p_request_id is null or p_new_quote_id is null or p_idempotency_key is null
     or nullif(btrim(p_new_address),'') is null
     or length(btrim(p_new_address)) not between 5 and 500 then
    raise exception 'Valid request, quote, address, and idempotency key are required' using errcode='22023';
  end if;

  v_payload := jsonb_build_object(
    'request_id',p_request_id,'quote_id',p_new_quote_id,'address',btrim(p_new_address)
  );
  v_hash := extensions.digest(convert_to(v_payload::text,'UTF8'),'sha256');

  -- Lock the order so two simultaneous destination changes cannot both win.
  select * into v_request
  from public.service_requests
  where id=p_request_id and request_type='food_order' and created_by=v_actor
  for update;
  if v_request.id is null then
    raise exception 'Food order not found for this customer' using errcode='42501';
  end if;
  if lower(coalesce(v_request.status,'')) in ('delivered','completed','cancelled','canceled') then
    raise exception 'Destination can no longer be changed for this order' using errcode='55000';
  end if;

  -- Serialize destination acceptance against delivery completion. If delivery wins
  -- the row lock, this transaction observes delivered and refuses the change; if this
  -- transaction wins, the delivered trigger waits and then sees the accepted delta.
  perform a.id
  from public.platform_delivery_assignments a
  join public.service_requests d on d.id=a.delivery_request_id
  where d.parent_request_id=p_request_id
  order by a.id
  for update of a;
  if exists (
    select 1
    from public.platform_delivery_assignments a
    join public.service_requests d on d.id=a.delivery_request_id
    where d.parent_request_id=p_request_id and a.status='delivered'
  ) then
    raise exception 'Delivery was completed before destination acceptance' using errcode='55000';
  end if;

  select * into v_handoff
  from public.delivery_handoff_details
  where request_id=p_request_id
  for update;
  if v_handoff.request_id is null then
    raise exception 'Delivery address record is missing' using errcode='55000';
  end if;

  select * into v_original
  from public.restaurant_order_delivery_fee_snapshots
  where request_id=p_request_id;
  if v_original.request_id is null then
    raise exception 'Original immutable delivery quote snapshot is missing' using errcode='55000';
  end if;

  select * into v_current_change
  from public.restaurant_order_destination_change_events
  where request_id=p_request_id
  order by accepted_at desc, id desc
  limit 1;

  if v_current_change.id is null then
    v_previous_fee := v_original.delivery_fee_piasters;
    select * into v_previous_quote
    from public.restaurant_delivery_quotes
    where id=v_original.quote_id;
  else
    -- Keep customer-approved payable delivery fee monotonic across repeated changes.
    select v_original.delivery_fee_piasters + coalesce(sum(e.incremental_fee_piasters),0)
      into v_previous_fee
    from public.restaurant_order_destination_change_events e
    where e.request_id=p_request_id;
    select * into v_previous_quote
    from public.restaurant_delivery_quotes
    where id=v_current_change.proposed_quote_id;
  end if;
  if v_previous_quote.id is null then
    raise exception 'Current accepted route quote is missing' using errcode='55000';
  end if;

  select * into v_new_quote
  from public.restaurant_delivery_quotes
  where id=p_new_quote_id
  for update;
  if v_new_quote.id is null
     or v_new_quote.customer_user_id is distinct from v_actor
     or v_new_quote.restaurant_organization_id is distinct from v_original.restaurant_organization_id
     or v_new_quote.expires_at<=now()
     or v_new_quote.consumed_by_request_id is not null
     or v_new_quote.consumed_at is not null
     or v_new_quote.route_distance_meters<=0
     or v_new_quote.delivery_fee_piasters<0
     or v_new_quote.policy_version is distinct from v_previous_quote.policy_version
     or v_new_quote.pickup_location_version is distinct from v_previous_quote.pickup_location_version
     or v_new_quote.pickup_latitude is distinct from v_previous_quote.pickup_latitude
     or v_new_quote.pickup_longitude is distinct from v_previous_quote.pickup_longitude then
    raise exception 'New route quote is expired, consumed, or incompatible with the accepted order' using errcode='22023';
  end if;

  v_increment := greatest(0,v_new_quote.delivery_fee_piasters-v_previous_fee);

  -- Consume the new route quote and update the delivery address in this same transaction.
  update public.restaurant_delivery_quotes
  set consumed_by_request_id=p_request_id,consumed_at=now()
  where id=p_new_quote_id and consumed_by_request_id is null
    and consumed_at is null and expires_at>now();
  get diagnostics v_rows = row_count;
  if v_rows<>1 then
    raise exception 'New route quote was concurrently consumed or expired' using errcode='40001';
  end if;

  update public.delivery_handoff_details
  set dropoff_address=btrim(p_new_address),
      dropoff_latitude=v_new_quote.dropoff_latitude,
      dropoff_longitude=v_new_quote.dropoff_longitude,
      updated_at=now()
  where request_id=p_request_id;

  insert into public.restaurant_order_destination_change_events(
    request_id,customer_user_id,idempotency_key,payload_hash,
    original_quote_id,proposed_quote_id,
    previous_address,accepted_address,
    previous_latitude,previous_longitude,accepted_latitude,accepted_longitude,
    previous_distance_meters,accepted_distance_meters,
    previous_delivery_fee_piasters,accepted_delivery_fee_piasters,
    incremental_fee_piasters
  ) values (
    p_request_id,v_actor,p_idempotency_key,v_hash,
    v_previous_quote.id,v_new_quote.id,
    v_handoff.dropoff_address,btrim(p_new_address),
    v_handoff.dropoff_latitude,v_handoff.dropoff_longitude,
    v_new_quote.dropoff_latitude,v_new_quote.dropoff_longitude,
    v_previous_quote.route_distance_meters,v_new_quote.route_distance_meters,
    v_previous_fee,v_new_quote.delivery_fee_piasters,v_increment
  )
  returning * into v_existing;

  return jsonb_build_object(
    'success',true,'replayed',false,'event_id',v_existing.id,
    'previous_delivery_fee_piasters',v_previous_fee,
    'accepted_delivery_fee_piasters',v_new_quote.delivery_fee_piasters,
    'incremental_fee_piasters',v_increment,
    'accepted_distance_meters',v_new_quote.route_distance_meters
  );
end
$function$;

revoke all on function public.accept_my_food_order_destination_change(uuid,uuid,text,uuid) from public,anon;
grant execute on function public.accept_my_food_order_destination_change(uuid,uuid,text,uuid) to authenticated;

comment on table public.restaurant_order_destination_change_events is
  'Append-only customer-approved destination changes. Incremental delivery fee is recorded separately; original checkout snapshot is never overwritten.';

commit;
