-- Period-based commercial invoices: prevent duplicate billing cycles while allowing renewals.
-- Feature branch only. Do not apply to production before isolated PostgreSQL tests.

begin;

alter table commercial.invoices
  add column if not exists billing_period_start date,
  add column if not exists billing_period_end date;

alter table commercial.invoices
  add constraint commercial_invoice_billing_period_pair_check
  check (
    (billing_period_start is null and billing_period_end is null)
    or
    (billing_period_start is not null and billing_period_end is not null
      and billing_period_end >= billing_period_start)
  );

create unique index if not exists commercial_invoice_license_period_unique
  on commercial.invoices(license_id, billing_period_start, billing_period_end)
  where status <> 'void'
    and billing_period_start is not null
    and billing_period_end is not null;

create or replace function public.commercial_owner_issue_invoice_for_period(
  p_license_id uuid,
  p_period_start date,
  p_period_end date,
  p_amount numeric default null,
  p_due_at timestamptz default null
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  v_license commercial.tenant_licenses%rowtype;
  v_tenant commercial.business_tenants%rowtype;
  v_mode text;
  v_currency text;
  v_amount numeric(12,2);
  v_commission_type text := 'none';
  v_commission_value numeric(12,2) := 0;
  v_commission numeric(12,2) := 0;
  v_invoice_id uuid;
  v_invoice_number text;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if p_period_start is null or p_period_end is null or p_period_end < p_period_start then
    raise exception 'valid billing period start and end are required' using errcode = '22023';
  end if;

  select * into v_license
  from commercial.tenant_licenses
  where id = p_license_id
  for update;
  if not found then raise exception 'license not found' using errcode = '22023'; end if;

  select * into v_tenant
  from commercial.business_tenants
  where id = v_license.tenant_id;
  if not found then raise exception 'tenant not found' using errcode = '22023'; end if;
  if (v_tenant.source_type = 'direct' and v_license.reseller_id is not null)
     or (v_tenant.source_type = 'reseller' and v_license.reseller_id is null)
     or v_tenant.reseller_id is distinct from v_license.reseller_id then
    raise exception 'tenant and license reseller attribution do not match' using errcode = '22023';
  end if;

  if exists (
    select 1 from commercial.invoices i
    where i.license_id = p_license_id
      and i.billing_period_start = p_period_start
      and i.billing_period_end = p_period_end
      and i.status <> 'void'
  ) then
    raise exception 'an invoice already exists for this license and billing period' using errcode = '23505';
  end if;

  v_amount := round(coalesce(p_amount, v_license.purchased_price),2);
  if v_amount is null or v_amount <= 0 then
    raise exception 'invoice amount must be positive' using errcode = '22023';
  end if;
  v_currency := v_license.currency;
  v_mode := case when v_license.reseller_id is null then 'direct' else v_license.collection_mode_snapshot end;

  if v_license.reseller_id is not null then
    select t.commission_type, t.commission_value, t.currency
      into v_commission_type, v_commission_value, v_currency
    from commercial.reseller_financial_terms t
    where t.reseller_id = v_license.reseller_id
      and t.effective_from <= now();
    if found then
      if v_currency <> v_license.currency then
        raise exception 'reseller commission currency does not match license currency' using errcode = '22023';
      end if;
    else
      v_commission_type := 'none';
      v_commission_value := 0;
    end if;
    if v_commission_type = 'percent' then
      v_commission := round(v_amount * v_commission_value / 100, 2);
    elsif v_commission_type = 'fixed' then
      v_commission := least(v_amount, v_commission_value);
    end if;
  end if;

  v_invoice_number := 'MF-' || to_char(clock_timestamp(),'YYYYMMDDHH24MISSMS')
    || '-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));

  insert into commercial.invoices(
    invoice_number, tenant_id, license_id, reseller_id, source_type,
    collection_mode_snapshot, currency, amount, commission_type_snapshot,
    commission_value_snapshot, reseller_commission_amount, maaref_due_amount,
    billing_period_start, billing_period_end, due_at, issued_by, terms_snapshot
  ) values (
    v_invoice_number, v_license.tenant_id, v_license.id, v_license.reseller_id,
    v_tenant.source_type, v_mode, v_currency, v_amount, v_commission_type,
    v_commission_value, v_commission, v_amount-v_commission,
    p_period_start, p_period_end, p_due_at, auth.uid(),
    pg_catalog.jsonb_build_object(
      'license_price',v_license.purchased_price,
      'collection_mode_snapshot',v_mode,
      'commission_type',v_commission_type,
      'commission_value',v_commission_value,
      'commission_amount',v_commission,
      'billing_period_start',p_period_start,
      'billing_period_end',p_period_end
    )
  ) returning id into v_invoice_id;

  insert into commercial.financial_ledger(
    invoice_id,reseller_id,tenant_id,event_type,amount,currency,actor_user_id,metadata
  ) values (
    v_invoice_id,v_license.reseller_id,v_license.tenant_id,'invoice_issued',
    v_amount,v_currency,auth.uid(),
    pg_catalog.jsonb_build_object(
      'invoice_number',v_invoice_number,
      'collection_mode',v_mode,
      'billing_period_start',p_period_start,
      'billing_period_end',p_period_end
    )
  );
  return v_invoice_id;
end;
$$;

-- The legacy RPC cannot attach a billing period and would bypass cycle-level deduplication.
revoke all on function public.commercial_owner_issue_invoice(uuid,numeric,timestamptz)
  from public, anon, authenticated;
revoke all on function public.commercial_owner_issue_invoice_for_period(uuid,date,date,numeric,timestamptz)
  from public, anon, authenticated;
grant execute on function public.commercial_owner_issue_invoice_for_period(uuid,date,date,numeric,timestamptz)
  to authenticated;

commit;
