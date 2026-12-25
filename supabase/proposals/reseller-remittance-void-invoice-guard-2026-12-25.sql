-- PROPOSAL ONLY — DO NOT APPLY TO THE LIVE DATABASE.
-- Grounded in the currently inspected definitions of these two functions.
-- Purpose: reject reseller remittance reporting/review when its invoice is void.
-- No table, index, grant, or unrelated function changes are included.
-- Validate against a disposable clone of the exact schema before any deployment.

CREATE OR REPLACE FUNCTION public.commercial_reseller_report_remittance(
  p_invoice_id uuid,
  p_amount numeric,
  p_payment_reference text DEFAULT NULL::text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  v_reseller_id uuid;
  v_invoice commercial.invoices%rowtype;
  v_report_id uuid;
  v_reported numeric(12,2);
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode = '42501';
  end if;

  select r.id into v_reseller_id
  from commercial.resellers r
  where r.owner_user_id = auth.uid() and r.status = 'active'
  order by r.created_at desc
  limit 1;

  if v_reseller_id is null then
    raise exception 'active reseller account required' using errcode = '42501';
  end if;

  select * into v_invoice
  from commercial.invoices
  where id = p_invoice_id and reseller_id = v_reseller_id
  for update;

  if not found or v_invoice.collection_mode_snapshot <> 'reseller' then
    raise exception 'reseller-collected invoice not found' using errcode = '42501';
  end if;

  if v_invoice.status = 'void' then
    raise exception 'void invoice cannot receive a remittance report' using errcode = '22023';
  end if;

  if p_amount is null or p_amount <= 0 then
    raise exception 'remittance amount must be positive' using errcode = '22023';
  end if;

  select coalesce(sum(amount),0) into v_reported
  from commercial.settlement_records
  where invoice_id = p_invoice_id and status in ('pending','confirmed');

  if v_reported + p_amount > v_invoice.maaref_due_amount then
    raise exception 'reported remittance exceeds Maaref amount due' using errcode = '22023';
  end if;

  insert into commercial.settlement_records(
    invoice_id,reseller_id,amount,currency,payment_reference,created_by
  ) values (
    p_invoice_id,v_reseller_id,round(p_amount,2),v_invoice.currency,
    nullif(btrim(coalesce(p_payment_reference,'')), ''),auth.uid()
  ) returning id into v_report_id;

  insert into commercial.financial_ledger(
    invoice_id,reseller_id,tenant_id,event_type,amount,currency,actor_user_id,reference_id,metadata
  ) values (
    p_invoice_id,v_reseller_id,v_invoice.tenant_id,'reseller_remittance_reported',
    round(p_amount,2),v_invoice.currency,auth.uid(),v_report_id,
    pg_catalog.jsonb_build_object('confirmed',false)
  );

  return v_report_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.commercial_owner_review_remittance(
  p_settlement_id uuid,
  p_decision text,
  p_note text DEFAULT NULL::text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  v_settlement commercial.settlement_records%rowtype;
  v_invoice commercial.invoices%rowtype;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;

  if p_decision not in ('confirm','reject') then
    raise exception 'decision must be confirm or reject' using errcode = '22023';
  end if;

  select * into v_settlement
  from commercial.settlement_records
  where id = p_settlement_id
  for update;

  if not found or v_settlement.status <> 'pending' then
    raise exception 'pending settlement not found' using errcode = '22023';
  end if;

  select * into v_invoice
  from commercial.invoices
  where id = v_settlement.invoice_id
  for update;

  if not found then
    raise exception 'invoice for settlement was not found' using errcode = '22023';
  end if;

  if p_decision = 'confirm' and v_invoice.status = 'void' then
    raise exception 'void invoice remittance cannot be confirmed' using errcode = '22023';
  end if;

  update commercial.settlement_records set
    status = case when p_decision = 'confirm' then 'confirmed' else 'rejected' end,
    confirmed_by = auth.uid(),
    confirmed_at = now(),
    review_note = nullif(btrim(coalesce(p_note,'')), '')
  where id = p_settlement_id;

  insert into commercial.financial_ledger(
    invoice_id,reseller_id,tenant_id,event_type,amount,currency,actor_user_id,reference_id,metadata
  ) values (
    v_invoice.id,v_invoice.reseller_id,v_invoice.tenant_id,
    case when p_decision = 'confirm' then 'reseller_remittance_confirmed' else 'reseller_remittance_rejected' end,
    case when p_decision = 'confirm' then v_settlement.amount else -v_settlement.amount end,
    v_invoice.currency,auth.uid(),p_settlement_id,
    pg_catalog.jsonb_build_object('review_note',p_note)
  );
end;
$function$;

-- Existing SECURITY DEFINER/search_path and grants are intentionally preserved.
-- This file is a review artifact, not an approved migration. Do not execute it on production.


-- Also guard collection-report verification: a report may be rejected to close
-- it, but must never be verified as a payment against a void invoice.
CREATE OR REPLACE FUNCTION public.commercial_owner_review_collection_report(
  p_report_id uuid,
  p_decision text,
  p_note text DEFAULT NULL::text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  v_report commercial.collection_reports%rowtype;
  v_invoice commercial.invoices%rowtype;
  v_confirmed numeric(12,2);
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;

  if p_decision not in ('verify','reject') then
    raise exception 'decision must be verify or reject' using errcode = '22023';
  end if;

  select * into v_report
  from commercial.collection_reports
  where id = p_report_id
  for update;

  if not found or v_report.status <> 'reported' then
    raise exception 'pending collection report not found' using errcode = '22023';
  end if;

  select * into v_invoice
  from commercial.invoices
  where id = v_report.invoice_id
  for update;

  if not found then
    raise exception 'invoice for collection report was not found' using errcode = '22023';
  end if;

  if p_decision = 'verify' and v_invoice.status = 'void' then
    raise exception 'void invoice collection report cannot be verified' using errcode = '22023';
  end if;

  update commercial.collection_reports set
    status = case when p_decision = 'verify' then 'verified' else 'rejected' end,
    reviewed_by = auth.uid(),
    reviewed_at = now(),
    review_note = nullif(btrim(coalesce(p_note,'')), '')
  where id = p_report_id;

  if p_decision = 'verify' then
    select coalesce(sum(reported_amount),0) into v_confirmed
    from commercial.collection_reports
    where invoice_id = v_invoice.id and status = 'verified';

    update commercial.invoices set
      status = case when v_confirmed >= amount then 'paid'
                    when v_confirmed > 0 then 'partially_paid'
                    else status end
    where id = v_invoice.id;
  end if;

  insert into commercial.financial_ledger(
    invoice_id,reseller_id,tenant_id,event_type,amount,currency,actor_user_id,reference_id,metadata
  ) values (
    v_invoice.id,v_invoice.reseller_id,v_invoice.tenant_id,
    case when p_decision = 'verify' then 'reseller_collection_verified'
         else 'collection_report_rejected' end,
    case when p_decision = 'verify' then v_report.reported_amount
         else -v_report.reported_amount end,
    v_invoice.currency,auth.uid(),p_report_id,
    pg_catalog.jsonb_build_object('review_note',p_note)
  );
end;
$function$;
