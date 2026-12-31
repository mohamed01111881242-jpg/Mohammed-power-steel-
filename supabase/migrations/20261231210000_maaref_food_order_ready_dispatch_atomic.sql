begin;

-- One transaction boundary for the kitchen-ready transition and courier task creation.
-- If pickup validation or delivery dispatch fails, the ready transition is rolled back.
create or replace function public.mark_restaurant_food_order_ready_and_prepare_delivery_v2(
  p_restaurant_organization_id uuid,
  p_food_order_request_id uuid,
  p_prep_minutes integer,
  p_kitchen_note text,
  p_pickup_address text,
  p_pickup_latitude double precision,
  p_pickup_longitude double precision,
  p_pickup_accuracy_m double precision,
  p_ready_at timestamptz,
  p_dropoff_city text,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_stage text;
  v_delivery_request_id uuid;
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_restaurant_organization_id, array['owner','admin','manager'])
     or not exists (
       select 1 from public.organizations
       where id = p_restaurant_organization_id and account_type = 'restaurant'
     ) then
    raise exception 'Restaurant manager access required' using errcode = '42501';
  end if;

  -- This RPC is deliberately only for the terminal kitchen-ready action.
  -- The called transition RPC locks the order and enforces the legal state machine.
  v_stage := public.update_restaurant_order_stage_v2(
    p_restaurant_organization_id,
    p_food_order_request_id,
    'ready',
    p_prep_minutes,
    p_kitchen_note,
    null
  );

  if v_stage <> 'ready' then
    raise exception 'Food order could not enter ready state';
  end if;

  -- Existing delivery-task logic is reused: it validates pickup/dropoff data,
  -- persists route and handoff details, then invokes the existing dispatch engine.
  -- Its work is in this same PostgreSQL transaction.
  v_delivery_request_id := public.create_restaurant_food_order_delivery_request(
    p_restaurant_organization_id,
    p_food_order_request_id,
    'توصيل طلب مطعم جاهز',
    p_pickup_address,
    p_pickup_latitude,
    p_pickup_longitude,
    p_pickup_accuracy_m,
    p_ready_at,
    p_dropoff_city,
    p_notes
  );

  if v_delivery_request_id is null then
    raise exception 'Courier delivery task was not created';
  end if;

  return v_delivery_request_id;
end;
$function$;

revoke all on function public.mark_restaurant_food_order_ready_and_prepare_delivery_v2(
  uuid,uuid,integer,text,text,double precision,double precision,double precision,timestamptz,text,text
) from public, anon;
grant execute on function public.mark_restaurant_food_order_ready_and_prepare_delivery_v2(
  uuid,uuid,integer,text,text,double precision,double precision,double precision,timestamptz,text,text
) to authenticated;

commit;
