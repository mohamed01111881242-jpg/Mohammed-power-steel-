-- PROPOSAL ONLY. Do not apply until isolated PostgreSQL validation and caller review.
-- Server-derived payment expectation wrapper. The courier cannot supply or override
-- the expected customer total/payment method; only actual cash evidence is client input.
begin;

create or replace function public.record_my_platform_courier_collection_from_snapshot(
  p_assignment_id uuid,
  p_cash_collected_piasters bigint,
  p_cash_delivery_component_piasters bigint,
  p_cash_product_unit_component_piasters bigint,
  p_idempotency_key text,
  p_source_reference text default ''
) returns uuid
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_user uuid := (select auth.uid());
  v_assignment public.platform_delivery_assignments%rowtype;
  v_parent_request uuid;
  v_snapshot public.restaurant_order_payment_snapshots%rowtype;
  v_payment_method text;
  v_destination_delta_piasters bigint := 0;
  v_expected_delivery_fee_piasters bigint := 0;
  v_expected_customer_amount_piasters bigint := 0;
  v_event_id uuid;
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if p_assignment_id is null or length(trim(coalesce(p_idempotency_key,'')))<12 then
    raise exception 'Assignment and stable idempotency key are required';
  end if;
  if p_cash_collected_piasters is null or p_cash_collected_piasters<0
     or p_cash_delivery_component_piasters is null or p_cash_delivery_component_piasters<0
     or p_cash_product_unit_component_piasters is null or p_cash_product_unit_component_piasters<0 then
    raise exception 'Actual collected amounts must be non-negative';
  end if;

  select * into v_assignment
  from public.platform_delivery_assignments a
  where a.id=p_assignment_id and a.courier_user_id=v_user
  for update;
  if not found then
    raise exception 'This delivery is not assigned to the current courier' using errcode='42501';
  end if;
  if v_assignment.status<>'delivered' then
    raise exception 'Cash evidence can only be recorded after confirmed delivery';
  end if;

  select r.parent_request_id into v_parent_request
  from public.service_requests r
  where r.id=v_assignment.delivery_request_id;

  if v_parent_request is null then
    raise exception 'Parent food order is missing; manual finance review required';
  end if;

  select * into v_snapshot
  from public.restaurant_order_payment_snapshots s
  where s.request_id=v_parent_request;
  if not found then
    raise exception 'Immutable payment snapshot is missing; no cash debt may be inferred';
  end if;

  -- Sum only accepted positive deltas. The immutable checkout snapshot is never
  -- rewritten, and the same delta sum feeds the expected customer and delivery caps.
  select coalesce(sum(e.incremental_fee_piasters),0)::bigint
    into v_destination_delta_piasters
  from public.restaurant_order_destination_change_events e
  where e.request_id=v_parent_request;
  v_expected_delivery_fee_piasters :=
    v_snapshot.delivery_fee_piasters + v_destination_delta_piasters;
  v_expected_customer_amount_piasters :=
    v_snapshot.expected_customer_amount_piasters + v_destination_delta_piasters;

  if v_snapshot.payment_method='cash_on_delivery' then
    v_payment_method:='cash';
    if p_cash_collected_piasters>v_expected_customer_amount_piasters
       or p_cash_delivery_component_piasters>v_expected_delivery_fee_piasters
       or p_cash_product_unit_component_piasters>v_snapshot.product_unit_fee_piasters
       or p_cash_delivery_component_piasters+p_cash_product_unit_component_piasters>p_cash_collected_piasters then
      raise exception 'Actual collection exceeds immutable order components or has inconsistent allocation';
    end if;
  elsif v_snapshot.payment_method='online' then
    v_payment_method:='online';
    if p_cash_collected_piasters<>0
       or p_cash_delivery_component_piasters<>0
       or p_cash_product_unit_component_piasters<>0 then
      raise exception 'Online-paid order cannot be recorded as courier cash';
    end if;
  else
    raise exception 'Unsupported payment snapshot method';
  end if;

  v_event_id:=public.record_platform_courier_collection(
    p_assignment_id,
    v_payment_method,
    v_expected_customer_amount_piasters,
    p_cash_collected_piasters,
    p_cash_delivery_component_piasters,
    p_cash_product_unit_component_piasters,
    p_source_reference,
    p_idempotency_key
  );
  return v_event_id;
end
$function$;

revoke all on function public.record_my_platform_courier_collection_from_snapshot(
  uuid,bigint,bigint,bigint,text,text
) from public,anon;
grant execute on function public.record_my_platform_courier_collection_from_snapshot(
  uuid,bigint,bigint,bigint,text,text
) to authenticated;

commit;
