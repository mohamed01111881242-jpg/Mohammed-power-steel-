-- PROPOSAL ONLY. DO NOT APPLY TO PRODUCTION.
-- Versioned idempotent RPCs. Existing v1 RPCs intentionally remain untouched
-- until every caller is migrated and the old entry points can be retired safely.
-- Grounded against live read-only definitions and column metadata as of 2026-12-25.

begin;

create table if not exists commercial.financial_mutation_requests (
  actor_user_id uuid not null,
  operation_key text not null check (operation_key in ('central_payment_confirm_v2','reseller_remittance_report_v2')),
  idempotency_key uuid not null,
  payload_hash bytea not null check (octet_length(payload_hash)=32),
  result_entity_id text,
  created_at timestamptz not null default now(),
  primary key (actor_user_id,operation_key,idempotency_key)
);

revoke all on commercial.financial_mutation_requests from public, anon, authenticated;

create or replace function public.commercial_owner_confirm_central_payment_v2(
  p_invoice_id uuid,
  p_amount numeric,
  p_idempotency_key uuid,
  p_payment_reference text default null
)
returns bigint
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_invoice commercial.invoices%rowtype;
  v_paid numeric(12,2);
  v_amount numeric(12,2);
  v_hash bytea;
  v_existing_hash bytea;
  v_result text;
  v_ledger_id bigint;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode='42501';
  end if;
  if v_actor is null or p_idempotency_key is null then
    raise exception 'authenticated actor and idempotency key are required' using errcode='22023';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'payment amount must be positive' using errcode='22023';
  end if;
  v_amount := round(p_amount,2);
  if v_amount <= 0 then
    raise exception 'payment amount must be at least one minor currency unit' using errcode='22023';
  end if;

  v_hash := extensions.digest(convert_to(
    pg_catalog.jsonb_build_object(
      'invoice_id',p_invoice_id,
      'amount',v_amount,
      'payment_reference',p_payment_reference
    )::text,'UTF8'),'sha256');

  insert into commercial.financial_mutation_requests(
    actor_user_id,operation_key,idempotency_key,payload_hash
  ) values (v_actor,'central_payment_confirm_v2',p_idempotency_key,v_hash)
  on conflict (actor_user_id,operation_key,idempotency_key) do nothing;

  select payload_hash,result_entity_id into v_existing_hash,v_result
  from commercial.financial_mutation_requests
  where actor_user_id=v_actor
    and operation_key='central_payment_confirm_v2'
    and idempotency_key=p_idempotency_key
  for update;

  if v_existing_hash is distinct from v_hash then
    raise exception 'idempotency key was already used with a different payload' using errcode='22023';
  end if;
  if v_result is not null then
    return v_result::bigint;
  end if;

  select * into v_invoice
  from commercial.invoices where id=p_invoice_id for update;
  if not found or v_invoice.status='void' then
    raise exception 'valid invoice not found' using errcode='22023';
  end if;
  if v_invoice.collection_mode_snapshot not in ('central','direct') then
    raise exception 'central payment confirmation is not valid for reseller-collected invoices' using errcode='22023';
  end if;

  select coalesce(sum(amount),0) into v_paid
  from commercial.financial_ledger
  where invoice_id=p_invoice_id and event_type='central_payment_confirmed';
  if v_paid+v_amount>v_invoice.amount then
    raise exception 'confirmed payment exceeds invoice amount' using errcode='22023';
  end if;

  insert into commercial.financial_ledger(
    invoice_id,reseller_id,tenant_id,event_type,amount,currency,actor_user_id,metadata
  ) values (
    p_invoice_id,v_invoice.reseller_id,v_invoice.tenant_id,'central_payment_confirmed',
    v_amount,v_invoice.currency,v_actor,
    pg_catalog.jsonb_build_object('payment_reference',p_payment_reference,'idempotency_key',p_idempotency_key)
  ) returning id into v_ledger_id;

  update commercial.invoices
  set status=case when v_paid+v_amount>=amount then 'paid' else 'partially_paid' end
  where id=p_invoice_id;

  update commercial.financial_mutation_requests
  set result_entity_id=v_ledger_id::text
  where actor_user_id=v_actor and operation_key='central_payment_confirm_v2'
    and idempotency_key=p_idempotency_key;

  return v_ledger_id;
end;
$function$;

create or replace function public.commercial_reseller_report_remittance_v2(
  p_invoice_id uuid,
  p_amount numeric,
  p_idempotency_key uuid,
  p_payment_reference text default null
)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_reseller_id uuid;
  v_invoice commercial.invoices%rowtype;
  v_report_id uuid;
  v_reported numeric(12,2);
  v_amount numeric(12,2);
  v_hash bytea;
  v_existing_hash bytea;
  v_result text;
begin
  if v_actor is null or p_idempotency_key is null then
    raise exception 'authenticated actor and idempotency key are required' using errcode='22023';
  end if;
  if p_amount is null or p_amount<=0 then
    raise exception 'remittance amount must be positive' using errcode='22023';
  end if;
  v_amount:=round(p_amount,2);
  if v_amount<=0 then
    raise exception 'remittance amount must be at least one minor currency unit' using errcode='22023';
  end if;

  v_hash:=extensions.digest(convert_to(
    pg_catalog.jsonb_build_object(
      'invoice_id',p_invoice_id,
      'amount',v_amount,
      'payment_reference',p_payment_reference
    )::text,'UTF8'),'sha256');

  insert into commercial.financial_mutation_requests(
    actor_user_id,operation_key,idempotency_key,payload_hash
  ) values (v_actor,'reseller_remittance_report_v2',p_idempotency_key,v_hash)
  on conflict (actor_user_id,operation_key,idempotency_key) do nothing;

  select payload_hash,result_entity_id into v_existing_hash,v_result
  from commercial.financial_mutation_requests
  where actor_user_id=v_actor
    and operation_key='reseller_remittance_report_v2'
    and idempotency_key=p_idempotency_key
  for update;

  if v_existing_hash is distinct from v_hash then
    raise exception 'idempotency key was already used with a different payload' using errcode='22023';
  end if;
  if v_result is not null then
    return v_result::uuid;
  end if;

  -- Resolve current reseller access only for a new mutation. An identical retry
  -- must return its committed result even if the reseller was later suspended.
  select r.id into v_reseller_id
  from commercial.resellers r
  where r.owner_user_id=v_actor and r.status='active'
  order by r.created_at desc limit 1;
  if v_reseller_id is null then
    raise exception 'active reseller account required' using errcode='42501';
  end if;

  select * into v_invoice
  from commercial.invoices
  where id=p_invoice_id and reseller_id=v_reseller_id
  for update;
  if not found or v_invoice.collection_mode_snapshot<>'reseller' then
    raise exception 'reseller-collected invoice not found' using errcode='42501';
  end if;
  if v_invoice.status='void' then
    raise exception 'void invoice cannot receive a remittance report' using errcode='22023';
  end if;

  select coalesce(sum(amount),0) into v_reported
  from commercial.settlement_records
  where invoice_id=p_invoice_id and status in ('pending','confirmed');
  if v_reported+v_amount>v_invoice.maaref_due_amount then
    raise exception 'reported remittance exceeds Maaref amount due' using errcode='22023';
  end if;

  insert into commercial.settlement_records(
    invoice_id,reseller_id,amount,currency,payment_reference,created_by
  ) values (
    p_invoice_id,v_reseller_id,v_amount,v_invoice.currency,
    nullif(btrim(coalesce(p_payment_reference,'')),''),v_actor
  ) returning id into v_report_id;

  insert into commercial.financial_ledger(
    invoice_id,reseller_id,tenant_id,event_type,amount,currency,actor_user_id,reference_id,metadata
  ) values (
    p_invoice_id,v_reseller_id,v_invoice.tenant_id,'reseller_remittance_reported',
    v_amount,v_invoice.currency,v_actor,v_report_id,
    pg_catalog.jsonb_build_object('confirmed',false,'idempotency_key',p_idempotency_key)
  );

  update commercial.financial_mutation_requests
  set result_entity_id=v_report_id::text
  where actor_user_id=v_actor and operation_key='reseller_remittance_report_v2'
    and idempotency_key=p_idempotency_key;

  return v_report_id;
end;
$function$;

revoke all on function public.commercial_owner_confirm_central_payment_v2(uuid,numeric,uuid,text) from public,anon;
revoke all on function public.commercial_reseller_report_remittance_v2(uuid,numeric,uuid,text) from public,anon;
grant execute on function public.commercial_owner_confirm_central_payment_v2(uuid,numeric,uuid,text) to authenticated;
grant execute on function public.commercial_reseller_report_remittance_v2(uuid,numeric,uuid,text) to authenticated;

commit;

-- Review notes:
-- 1. Existing v1 RPCs are intentionally not dropped/revoked in this proposal.
-- 2. Migrate all client callers to v2, test ACLs and concurrency, then retire v1.
-- 3. The v2 RPCs return stable result IDs; update client code to persist and reuse
--    one UUID key for network retries, and create a fresh key for each new action.
-- 4. Replay only on an exact disposable clone before any production approval.
