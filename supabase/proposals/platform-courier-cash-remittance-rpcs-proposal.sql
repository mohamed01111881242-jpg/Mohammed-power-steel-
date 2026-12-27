-- PROPOSAL ONLY. Depends on platform-courier-cash-remittance-proposal.sql
-- and platform-courier-completion-snapshot-proposal.sql.
-- Do not apply to production. These RPCs are unactivated design candidates.
begin;

create sequence if not exists public.platform_courier_remittance_receipt_seq;

create or replace function public.record_platform_courier_collection(
  p_assignment_id uuid,
  p_payment_method text,
  p_expected_customer_amount_piasters bigint,
  p_cash_collected_piasters bigint,
  p_cash_delivery_component_piasters bigint,
  p_cash_product_unit_component_piasters bigint,
  p_source_reference text,
  p_idempotency_key text
) returns uuid
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_user uuid := (select auth.uid());
  v_assignment public.platform_delivery_assignments%rowtype;
  v_id uuid;
  v_created boolean:=false;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_assignment_id is null or length(trim(coalesce(p_idempotency_key,'')))<12 then
    raise exception 'Assignment and stable idempotency key are required';
  end if;
  if p_payment_method not in ('cash','online','unknown')
     or p_expected_customer_amount_piasters is null or p_expected_customer_amount_piasters<0
     or p_cash_collected_piasters is null or p_cash_collected_piasters<0
     or coalesce(p_cash_delivery_component_piasters,-1)<0
     or coalesce(p_cash_product_unit_component_piasters,-1)<0
     or p_cash_collected_piasters>p_expected_customer_amount_piasters
     or p_cash_delivery_component_piasters+p_cash_product_unit_component_piasters>p_cash_collected_piasters
     or (p_payment_method<>'cash' and (p_cash_collected_piasters<>0
       or p_cash_delivery_component_piasters<>0 or p_cash_product_unit_component_piasters<>0)) then
    raise exception 'Invalid collection amounts or payment method';
  end if;

  select * into v_assignment
  from public.platform_delivery_assignments a
  where a.id=p_assignment_id and a.courier_user_id=v_user
  for update;
  if not found then raise exception 'This delivery is not assigned to the current courier' using errcode='42501'; end if;
  if v_assignment.status<>'delivered' then raise exception 'Collection can only be recorded after delivery handoff'; end if;

  insert into public.platform_courier_collection_events(
    assignment_id,delivery_request_id,courier_user_id,payment_method,
    expected_customer_amount_piasters,courier_cash_collected_piasters,
    courier_cash_delivery_component_piasters,courier_cash_product_unit_component_piasters,
    source_reference,idempotency_key,recorded_by,collected_at
  ) values (
    v_assignment.id,v_assignment.delivery_request_id,v_user,p_payment_method,
    p_expected_customer_amount_piasters,p_cash_collected_piasters,
    p_cash_delivery_component_piasters,p_cash_product_unit_component_piasters,
    nullif(left(trim(coalesce(p_source_reference,'')),300),''),p_idempotency_key,v_user,
    case when p_payment_method='cash' and p_cash_collected_piasters>0 then now() else null end
  )
  on conflict(idempotency_key) do nothing
  returning id into v_id;
  v_created:=v_id is not null;

  if v_id is null then
    select id into v_id from public.platform_courier_collection_events
    where idempotency_key=p_idempotency_key
      and assignment_id=v_assignment.id
      and courier_user_id=v_user
      and payment_method=p_payment_method
      and expected_customer_amount_piasters=p_expected_customer_amount_piasters
      and courier_cash_collected_piasters=p_cash_collected_piasters
      and courier_cash_delivery_component_piasters=p_cash_delivery_component_piasters
      and courier_cash_product_unit_component_piasters=p_cash_product_unit_component_piasters;
    if v_id is null then raise exception 'Idempotency key was already used with different collection data'; end if;
  end if;
  if v_created then
    insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
    values(v_user,'platform_courier_collection.recorded','platform_courier_collection_events',v_id,
      jsonb_build_object('assignment_id',v_assignment.id,'payment_method',p_payment_method,
        'cash_collected_piasters',p_cash_collected_piasters));
  end if;
  return v_id;
end
$function$;

create or replace function public.verify_platform_courier_collection(
  p_collection_event_id uuid,
  p_decision text,
  p_note text default ''
) returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare v_event public.platform_courier_collection_events%rowtype;
begin
  if auth.uid() is null or not public.admin_check_platform_permission('finance.manage') then
    raise exception 'Finance manage permission required' using errcode='42501';
  end if;
  if p_decision not in ('verified','disputed') then raise exception 'Decision must be verified or disputed'; end if;
  select * into v_event from public.platform_courier_collection_events
  where id=p_collection_event_id for update;
  if not found or v_event.verification_status<>'pending' then
    raise exception 'Collection event is missing or already reviewed';
  end if;
  if p_decision='verified' and v_event.payment_method='unknown' then
    raise exception 'Unknown payment method cannot be verified as courier cash';
  end if;
  update public.platform_courier_collection_events
  set verification_status=p_decision,verified_by=(select auth.uid()),verified_at=now()
  where id=p_collection_event_id;
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'platform_courier_collection.'||p_decision,'platform_courier_collection_events',
    p_collection_event_id,jsonb_build_object('note',left(coalesce(p_note,''),300)));
  return jsonb_build_object('id',p_collection_event_id,'status',p_decision);
end
$function$;

create or replace function public.assess_platform_courier_remittance(
  p_collection_event_id uuid,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_event public.platform_courier_collection_events%rowtype;
  v_fact public.platform_courier_delivery_completion_facts%rowtype;
  v_parent_request uuid;
  v_units bigint:=0;
  v_subtotal_piasters bigint:=0;
  v_product_fee_piasters bigint:=0;
  v_delivery_share_piasters bigint:=0;
  v_expected_product_fee_piasters bigint:=0;
  v_destination_delta_piasters bigint:=0;
  v_delivery_obligation uuid;
  v_product_obligation uuid;
begin
  if auth.uid() is null or not public.admin_check_platform_permission('finance.manage') then
    raise exception 'Finance manage permission required' using errcode='42501';
  end if;
  if length(trim(coalesce(p_idempotency_key,'')))<12 then raise exception 'Stable idempotency key required'; end if;

  select * into v_event from public.platform_courier_collection_events
  where id=p_collection_event_id for update;
  if not found or v_event.verification_status<>'verified' then
    raise exception 'Only verified collection events may be assessed';
  end if;
  if v_event.payment_method<>'cash' or v_event.courier_cash_collected_piasters=0 then
    return jsonb_build_object('status','no_courier_cash_due','obligations','[]'::jsonb);
  end if;

  select * into v_fact from public.platform_courier_delivery_completion_facts
  where assignment_id=v_event.assignment_id and delivery_request_id=v_event.delivery_request_id;
  if not found or v_fact.snapshot_status<>'awaiting_financial_ledger_validation'
     or v_fact.gross_delivery_fee_egp is null then
    raise exception 'A valid immutable delivery quote snapshot is required';
  end if;

  select r.parent_request_id into v_parent_request
  from public.service_requests r where r.id=v_event.delivery_request_id;
  if v_parent_request is not null then
    select coalesce(sum(e.incremental_fee_piasters),0)::bigint
      into v_destination_delta_piasters
    from public.restaurant_order_destination_change_events e
    where e.request_id=v_parent_request;
  end if;

  if v_event.courier_cash_delivery_component_piasters>
     round(v_fact.gross_delivery_fee_egp*100)::bigint+v_destination_delta_piasters then
    raise exception 'Collected delivery-fee component exceeds the original quote plus customer-approved destination increases';
  end if;

  if v_parent_request is not null then
    select coalesce(sum(i.quantity),0),coalesce(round(sum(i.line_total_egp)*100),0)
    into v_units,v_subtotal_piasters
    from public.restaurant_order_items i where i.request_id=v_parent_request;
  end if;
  v_expected_product_fee_piasters:=v_units*200;
  if v_subtotal_piasters<100000 then
    v_expected_product_fee_piasters:=least(v_expected_product_fee_piasters,1200);
  end if;
  if v_event.courier_cash_product_unit_component_piasters>v_expected_product_fee_piasters then
    raise exception 'Collected product-unit fee exceeds the approved order-based fee';
  end if;

  v_delivery_share_piasters:=round(v_event.courier_cash_delivery_component_piasters*0.15)::bigint;
  v_product_fee_piasters:=v_event.courier_cash_product_unit_component_piasters;

  if v_delivery_share_piasters>0 then
    insert into public.platform_courier_remittance_obligations(
      collection_event_id,courier_user_id,obligation_type,amount_piasters,
      policy_snapshot,idempotency_key,assessed_by
    ) values (
      v_event.id,v_event.courier_user_id,'maaref_delivery_share',v_delivery_share_piasters,
      jsonb_build_object('rate_percent',15,'cash_delivery_component_piasters',v_event.courier_cash_delivery_component_piasters,
        'gross_delivery_fee_egp',v_fact.gross_delivery_fee_egp),
      p_idempotency_key||':delivery-share',auth.uid()
    ) on conflict(collection_event_id,obligation_type) do nothing
    returning id into v_delivery_obligation;
    if v_delivery_obligation is null then
      select id into v_delivery_obligation from public.platform_courier_remittance_obligations
      where collection_event_id=v_event.id and obligation_type='maaref_delivery_share';
    end if;
  end if;

  if v_product_fee_piasters>0 then
    insert into public.platform_courier_remittance_obligations(
      collection_event_id,courier_user_id,obligation_type,amount_piasters,
      policy_snapshot,idempotency_key,assessed_by
    ) values (
      v_event.id,v_event.courier_user_id,'restaurant_product_unit_fee',v_product_fee_piasters,
      jsonb_build_object('rate_egp_per_unit',2,'units',v_units,'product_subtotal_piasters',v_subtotal_piasters,
        'cap_piasters',case when v_subtotal_piasters<100000 then 1200 else null end),
      p_idempotency_key||':product-unit-fee',auth.uid()
    ) on conflict(collection_event_id,obligation_type) do nothing
    returning id into v_product_obligation;
    if v_product_obligation is null then
      select id into v_product_obligation from public.platform_courier_remittance_obligations
      where collection_event_id=v_event.id and obligation_type='restaurant_product_unit_fee';
    end if;
  end if;

  return jsonb_build_object('status','assessed','delivery_share_piasters',v_delivery_share_piasters,
    'product_unit_fee_piasters',v_product_fee_piasters,
    'obligation_ids',jsonb_build_array(v_delivery_obligation,v_product_obligation));
end
$function$;

create or replace function public.post_platform_courier_remittance_receipt(
  p_courier_user_id uuid,
  p_payment_channel text,
  p_allocations jsonb,
  p_note text,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_receipt_id uuid;
  v_receipt_no text;
  v_total bigint:=0;
  v_item record;
  v_obligation public.platform_courier_remittance_obligations%rowtype;
  v_outstanding bigint;
  v_existing uuid;
  v_existing_courier uuid;
  v_existing_amount bigint;
  v_payload_total bigint;
  v_payload_mismatch boolean;
begin
  if auth.uid() is null or not public.admin_check_platform_permission('finance.manage') then
    raise exception 'Finance manage permission required' using errcode='42501';
  end if;
  if p_courier_user_id is null or p_payment_channel not in ('cash','bank_transfer','instapay','other')
     or jsonb_typeof(p_allocations)<>'array' or jsonb_array_length(p_allocations)=0
     or length(trim(coalesce(p_idempotency_key,'')))<12 then
    raise exception 'Courier, payment channel, allocations and idempotency key are required';
  end if;

  perform 1 from public.platform_courier_profiles
  where user_id=p_courier_user_id and approval_status='approved' for update;
  if not found then raise exception 'Approved Maaref courier profile not found'; end if;

  select coalesce(sum((x->>'amount_piasters')::bigint),0)
    into v_payload_total from jsonb_array_elements(p_allocations) x;
  if v_payload_total<=0 then raise exception 'Receipt amount must be positive'; end if;
  if (select count(*) from jsonb_array_elements(p_allocations)) <>
     (select count(distinct x->>'obligation_id') from jsonb_array_elements(p_allocations) x) then
    raise exception 'Duplicate obligation IDs are not allowed in one receipt';
  end if;

  select id,courier_user_id,amount_piasters
    into v_existing,v_existing_courier,v_existing_amount
  from public.platform_courier_remittance_receipts where idempotency_key=p_idempotency_key;
  if v_existing is not null then
    select exists(
      select 1 from jsonb_array_elements(p_allocations) x
      where not exists (
        select 1 from public.platform_courier_remittance_allocations a
        where a.receipt_id=v_existing
          and a.obligation_id=(x->>'obligation_id')::uuid
          and a.amount_piasters=(x->>'amount_piasters')::bigint
      )
    ) or (select count(*) from public.platform_courier_remittance_allocations a where a.receipt_id=v_existing)
      <> jsonb_array_length(p_allocations)
    into v_payload_mismatch;
    if v_existing_courier<>p_courier_user_id or v_existing_amount<>v_payload_total or v_payload_mismatch then
      raise exception 'Idempotency key was already used with a different receipt payload';
    end if;
    return jsonb_build_object('receipt_id',v_existing,'status','already_posted');
  end if;

  for v_item in
    select (x->>'obligation_id')::uuid obligation_id,(x->>'amount_piasters')::bigint amount_piasters
    from jsonb_array_elements(p_allocations) x order by (x->>'obligation_id')::uuid
  loop
    if v_item.amount_piasters is null or v_item.amount_piasters<=0 then raise exception 'Allocation must be positive'; end if;
    select * into v_obligation from public.platform_courier_remittance_obligations
    where id=v_item.obligation_id and courier_user_id=p_courier_user_id for update;
    if not found then raise exception 'Obligation does not belong to this courier'; end if;

    select v_obligation.amount_piasters
      -coalesce((select sum(a.amount_piasters) from public.platform_courier_remittance_allocations a
        where a.obligation_id=v_obligation.id),0)
      +coalesce((select sum(r.amount_piasters) from public.platform_courier_remittance_reversals r
        where r.obligation_id=v_obligation.id and r.receipt_id is not null),0)
      -coalesce((select sum(r.amount_piasters) from public.platform_courier_remittance_reversals r
        where r.obligation_id=v_obligation.id and r.receipt_id is null),0)
    into v_outstanding;
    if v_item.amount_piasters>v_outstanding then raise exception 'Receipt allocation exceeds outstanding obligation'; end if;
    v_total:=v_total+v_item.amount_piasters;
  end loop;

  if v_total<>v_payload_total then raise exception 'Receipt allocation total mismatch'; end if;
  if v_total<=0 then raise exception 'Receipt amount must be positive'; end if;
  v_receipt_no:='MR-'||to_char(now() at time zone 'Africa/Cairo','YYYYMMDD')||'-'||lpad(nextval('public.platform_courier_remittance_receipt_seq')::text,8,'0');

  insert into public.platform_courier_remittance_receipts(
    courier_user_id,receipt_number,amount_piasters,payment_channel,received_by,idempotency_key,note
  ) values (
    p_courier_user_id,v_receipt_no,v_total,p_payment_channel,auth.uid(),p_idempotency_key,left(coalesce(p_note,''),500)
  ) returning id into v_receipt_id;

  for v_item in
    select (x->>'obligation_id')::uuid obligation_id,(x->>'amount_piasters')::bigint amount_piasters
    from jsonb_array_elements(p_allocations) x order by (x->>'obligation_id')::uuid
  loop
    insert into public.platform_courier_remittance_allocations(
      receipt_id,obligation_id,courier_user_id,amount_piasters,idempotency_key
    ) values(v_receipt_id,v_item.obligation_id,p_courier_user_id,v_item.amount_piasters,
      p_idempotency_key||':'||v_item.obligation_id::text);
  end loop;

  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'platform_courier_remittance.receipt_posted','platform_courier_remittance_receipts',
    v_receipt_id,jsonb_build_object('receipt_number',v_receipt_no,'amount_piasters',v_total,'courier_user_id',p_courier_user_id));
  return jsonb_build_object('receipt_id',v_receipt_id,'receipt_number',v_receipt_no,'amount_piasters',v_total,'status','posted');
end
$function$;

create or replace function public.reverse_platform_courier_remittance_receipt(
  p_receipt_id uuid,
  p_reason text,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_receipt public.platform_courier_remittance_receipts%rowtype;
  v_allocation record;
  v_count integer:=0;
  v_courier uuid;
begin
  if auth.uid() is null or not public.admin_check_platform_permission('finance.manage') then
    raise exception 'Finance manage permission required' using errcode='42501';
  end if;
  if length(trim(coalesce(p_reason,'')))<5 or length(trim(coalesce(p_idempotency_key,'')))<12 then
    raise exception 'Reason and idempotency key are required';
  end if;
  select courier_user_id into v_courier from public.platform_courier_remittance_receipts where id=p_receipt_id;
  if v_courier is null then raise exception 'Receipt not found'; end if;
  perform 1 from public.platform_courier_profiles where user_id=v_courier for update;
  select * into v_receipt from public.platform_courier_remittance_receipts
  where id=p_receipt_id for update;
  if not found then raise exception 'Receipt not found'; end if;
  if exists(select 1 from public.platform_courier_remittance_reversals where receipt_id=p_receipt_id) then
    raise exception 'Receipt has already been reversed';
  end if;

  for v_allocation in
    select a.obligation_id,a.amount_piasters
    from public.platform_courier_remittance_allocations a
    where a.receipt_id=p_receipt_id order by a.obligation_id
  loop
    insert into public.platform_courier_remittance_reversals(
      receipt_id,obligation_id,amount_piasters,reason,reversed_by,idempotency_key
    ) values (
      p_receipt_id,v_allocation.obligation_id,v_allocation.amount_piasters,
      left(p_reason,500),auth.uid(),p_idempotency_key||':'||v_allocation.obligation_id::text
    );
    v_count:=v_count+1;
  end loop;
  if v_count=0 then raise exception 'Receipt has no allocations to reverse'; end if;
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'platform_courier_remittance.receipt_reversed','platform_courier_remittance_receipts',
    p_receipt_id,jsonb_build_object('reason',left(p_reason,500),'reversal_rows',v_count));
  return jsonb_build_object('receipt_id',p_receipt_id,'status','reversed','reversal_rows',v_count);
end
$function$;


create or replace function public.reverse_platform_courier_remittance_obligation(
  p_obligation_id uuid,
  p_amount_piasters bigint,
  p_reason text,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_obligation public.platform_courier_remittance_obligations%rowtype;
  v_outstanding bigint;
begin
  if auth.uid() is null or not public.admin_check_platform_permission('finance.manage') then
    raise exception 'Finance manage permission required' using errcode='42501';
  end if;
  if p_amount_piasters is null or p_amount_piasters<=0
     or length(trim(coalesce(p_reason,'')))<5
     or length(trim(coalesce(p_idempotency_key,'')))<12 then
    raise exception 'Positive amount, reason and idempotency key are required';
  end if;
  select * into v_obligation from public.platform_courier_remittance_obligations
  where id=p_obligation_id;
  if not found then raise exception 'Obligation not found'; end if;
  perform 1 from public.platform_courier_profiles
  where user_id=v_obligation.courier_user_id for update;
  select * into v_obligation from public.platform_courier_remittance_obligations
  where id=p_obligation_id for update;

  select v_obligation.amount_piasters
    -coalesce((select sum(a.amount_piasters) from public.platform_courier_remittance_allocations a
      where a.obligation_id=v_obligation.id),0)
    +coalesce((select sum(r.amount_piasters) from public.platform_courier_remittance_reversals r
      where r.obligation_id=v_obligation.id and r.receipt_id is not null),0)
    -coalesce((select sum(r.amount_piasters) from public.platform_courier_remittance_reversals r
      where r.obligation_id=v_obligation.id and r.receipt_id is null),0)
  into v_outstanding;
  if p_amount_piasters>v_outstanding then
    raise exception 'Obligation reversal exceeds unpaid outstanding balance; reverse allocated receipts first';
  end if;

  insert into public.platform_courier_remittance_reversals(
    obligation_id,amount_piasters,reason,reversed_by,idempotency_key
  ) values(p_obligation_id,p_amount_piasters,left(p_reason,500),auth.uid(),p_idempotency_key);

  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'platform_courier_remittance.obligation_reversed',
    'platform_courier_remittance_obligations',p_obligation_id,
    jsonb_build_object('amount_piasters',p_amount_piasters,'reason',left(p_reason,500)));
  return jsonb_build_object('obligation_id',p_obligation_id,'reversed_piasters',p_amount_piasters,'status','reversed');
end
$function$;

revoke all on function public.record_platform_courier_collection(uuid,text,bigint,bigint,bigint,bigint,text,text) from public,anon;
revoke all on function public.verify_platform_courier_collection(uuid,text,text) from public,anon;
revoke all on function public.assess_platform_courier_remittance(uuid,text) from public,anon;
revoke all on function public.post_platform_courier_remittance_receipt(uuid,text,jsonb,text,text) from public,anon;
revoke all on function public.reverse_platform_courier_remittance_receipt(uuid,text,text) from public,anon;
revoke all on function public.reverse_platform_courier_remittance_obligation(uuid,bigint,text,text) from public,anon;
grant execute on function public.record_platform_courier_collection(uuid,text,bigint,bigint,bigint,bigint,text,text) to authenticated;
grant execute on function public.verify_platform_courier_collection(uuid,text,text) to authenticated;
grant execute on function public.assess_platform_courier_remittance(uuid,text) to authenticated;
grant execute on function public.post_platform_courier_remittance_receipt(uuid,text,jsonb,text,text) to authenticated;
grant execute on function public.reverse_platform_courier_remittance_receipt(uuid,text,text) to authenticated;
grant execute on function public.reverse_platform_courier_remittance_obligation(uuid,bigint,text,text) to authenticated;

commit;
