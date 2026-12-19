-- Commercial invoicing, collection reporting and reseller settlement ledger.
-- Feature branch only. Do not apply to production before isolated PostgreSQL tests.
-- No commission is assumed: each reseller starts with no configured commission.

begin;

create table if not exists commercial.reseller_financial_terms (
  reseller_id uuid primary key references commercial.resellers(id) on delete restrict,
  commission_type text not null default 'none'
    check (commission_type in ('none','percent','fixed')),
  commission_value numeric(12,2) not null default 0 check (commission_value >= 0),
  currency text not null default 'EGP' check (currency ~ '^[A-Z]{3}$'),
  effective_from timestamptz not null default now(),
  updated_by uuid not null references auth.users(id) on delete restrict,
  updated_at timestamptz not null default now(),
  check (
    (commission_type = 'none' and commission_value = 0)
    or (commission_type = 'percent' and commission_value between 0 and 100)
    or (commission_type = 'fixed' and commission_value >= 0)
  )
);
alter table commercial.reseller_financial_terms enable row level security;

create table if not exists commercial.invoices (
  id uuid primary key default gen_random_uuid(),
  invoice_number text not null unique,
  tenant_id uuid not null references commercial.business_tenants(id) on delete restrict,
  license_id uuid not null references commercial.tenant_licenses(id) on delete restrict,
  reseller_id uuid references commercial.resellers(id) on delete restrict,
  source_type text not null check (source_type in ('direct','reseller')),
  collection_mode_snapshot text not null check (collection_mode_snapshot in ('central','reseller','direct')),
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  amount numeric(12,2) not null check (amount > 0),
  commission_type_snapshot text not null check (commission_type_snapshot in ('none','percent','fixed')),
  commission_value_snapshot numeric(12,2) not null default 0 check (commission_value_snapshot >= 0),
  reseller_commission_amount numeric(12,2) not null default 0 check (reseller_commission_amount >= 0),
  maaref_due_amount numeric(12,2) not null check (maaref_due_amount >= 0),
  status text not null default 'issued' check (status in ('issued','partially_paid','paid','void')),
  issued_at timestamptz not null default now(),
  due_at timestamptz,
  issued_by uuid not null references auth.users(id) on delete restrict,
  terms_snapshot jsonb not null default '{}'::jsonb check (jsonb_typeof(terms_snapshot) = 'object'),
  created_at timestamptz not null default now(),
  check ((source_type = 'direct' and reseller_id is null and collection_mode_snapshot = 'direct')
      or (source_type = 'reseller' and reseller_id is not null and collection_mode_snapshot in ('central','reseller'))),
  check (reseller_commission_amount <= amount),
  check (maaref_due_amount = amount - reseller_commission_amount)
);
create index if not exists commercial_invoices_tenant_idx on commercial.invoices(tenant_id, issued_at desc);
create index if not exists commercial_invoices_reseller_idx on commercial.invoices(reseller_id, issued_at desc);
alter table commercial.invoices enable row level security;

create table if not exists commercial.collection_reports (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references commercial.invoices(id) on delete restrict,
  reseller_id uuid not null references commercial.resellers(id) on delete restrict,
  reported_amount numeric(12,2) not null check (reported_amount > 0),
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  payment_reference text,
  report_note text,
  status text not null default 'reported' check (status in ('reported','verified','rejected')),
  reported_by uuid not null references auth.users(id) on delete restrict,
  reported_at timestamptz not null default now(),
  reviewed_by uuid references auth.users(id) on delete restrict,
  reviewed_at timestamptz,
  review_note text,
  check ((status = 'reported' and reviewed_by is null and reviewed_at is null)
      or (status <> 'reported' and reviewed_by is not null and reviewed_at is not null))
);
create index if not exists commercial_collection_reports_invoice_idx
  on commercial.collection_reports(invoice_id, reported_at desc);
alter table commercial.collection_reports enable row level security;

create table if not exists commercial.settlement_records (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references commercial.invoices(id) on delete restrict,
  reseller_id uuid not null references commercial.resellers(id) on delete restrict,
  collection_report_id uuid references commercial.collection_reports(id) on delete restrict,
  amount numeric(12,2) not null check (amount > 0),
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  status text not null default 'pending' check (status in ('pending','confirmed','rejected')),
  payment_reference text,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  confirmed_by uuid references auth.users(id) on delete restrict,
  confirmed_at timestamptz,
  review_note text,
  check ((status = 'pending' and confirmed_by is null and confirmed_at is null)
      or (status <> 'pending' and confirmed_by is not null and confirmed_at is not null))
);
create index if not exists commercial_settlement_records_reseller_idx
  on commercial.settlement_records(reseller_id, created_at desc);
alter table commercial.settlement_records enable row level security;

create table if not exists commercial.financial_ledger (
  id bigint generated always as identity primary key,
  invoice_id uuid references commercial.invoices(id) on delete restrict,
  reseller_id uuid references commercial.resellers(id) on delete restrict,
  tenant_id uuid references commercial.business_tenants(id) on delete restrict,
  event_type text not null check (event_type in (
    'invoice_issued','central_payment_confirmed','reseller_collection_reported',
    'reseller_collection_verified','reseller_remittance_reported',
    'reseller_remittance_confirmed','reseller_remittance_rejected',
    'collection_report_rejected','invoice_voided','adjustment','reversal'
  )),
  amount numeric(12,2) not null check (amount <> 0),
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  actor_user_id uuid references auth.users(id) on delete set null,
  occurred_at timestamptz not null default now(),
  reference_id uuid,
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata) = 'object')
);
create index if not exists commercial_financial_ledger_invoice_idx
  on commercial.financial_ledger(invoice_id, occurred_at desc);
create index if not exists commercial_financial_ledger_reseller_idx
  on commercial.financial_ledger(reseller_id, occurred_at desc);
alter table commercial.financial_ledger enable row level security;

create or replace function commercial.prevent_financial_record_mutation()
returns trigger language plpgsql set search_path = pg_catalog
as $$
begin
  raise exception 'commercial financial ledger records are append-only';
end;
$$;
revoke all on function commercial.prevent_financial_record_mutation() from public, anon, authenticated;
drop trigger if exists commercial_financial_ledger_immutable on commercial.financial_ledger;
create trigger commercial_financial_ledger_immutable before update or delete on commercial.financial_ledger
for each row execute function commercial.prevent_financial_record_mutation();

create or replace function public.commercial_owner_set_reseller_financial_terms(
  p_reseller_id uuid,
  p_commission_type text,
  p_commission_value numeric,
  p_currency text default 'EGP'
)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if p_commission_type not in ('none','percent','fixed')
     or p_commission_value is null or p_commission_value < 0
     or p_currency is null or p_currency !~ '^[A-Z]{3}$'
     or (p_commission_type = 'none' and p_commission_value <> 0)
     or (p_commission_type = 'percent' and p_commission_value > 100) then
    raise exception 'invalid reseller commission terms' using errcode = '22023';
  end if;
  if not exists (select 1 from commercial.resellers r where r.id = p_reseller_id) then
    raise exception 'reseller not found' using errcode = '22023';
  end if;
  insert into commercial.reseller_financial_terms(
    reseller_id, commission_type, commission_value, currency, effective_from, updated_by, updated_at
  ) values (
    p_reseller_id, p_commission_type, round(p_commission_value,2), p_currency, now(), auth.uid(), now()
  )
  on conflict (reseller_id) do update set
    commission_type = excluded.commission_type,
    commission_value = excluded.commission_value,
    currency = excluded.currency,
    effective_from = excluded.effective_from,
    updated_by = excluded.updated_by,
    updated_at = excluded.updated_at;
end;
$$;

create or replace function public.commercial_owner_issue_invoice(
  p_license_id uuid,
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
  select * into v_license from commercial.tenant_licenses where id = p_license_id for update;
  if not found then raise exception 'license not found' using errcode = '22023'; end if;
  select * into v_tenant from commercial.business_tenants where id = v_license.tenant_id;
  if (v_tenant.source_type = 'direct' and v_license.reseller_id is not null)
     or (v_tenant.source_type = 'reseller' and v_license.reseller_id is null)
     or v_tenant.reseller_id is distinct from v_license.reseller_id then
    raise exception 'tenant and license reseller attribution do not match' using errcode = '22023';
  end if;
  v_amount := round(coalesce(p_amount, v_license.purchased_price),2);
  if v_amount is null or v_amount <= 0 then raise exception 'invoice amount must be positive' using errcode = '22023'; end if;
  v_currency := v_license.currency;
  v_mode := case when v_license.reseller_id is null then 'direct' else v_license.collection_mode_snapshot end;

  if v_license.reseller_id is not null then
    select t.commission_type, t.commission_value, t.currency
      into v_commission_type, v_commission_value, v_currency
    from commercial.reseller_financial_terms t
    where t.reseller_id = v_license.reseller_id
      and t.effective_from <= now();
    if found then
      if v_currency <> (select l.currency from commercial.tenant_licenses l where l.id = p_license_id) then
        raise exception 'reseller commission currency does not match license currency' using errcode = '22023';
      end if;
    else
      v_commission_type := 'none'; v_commission_value := 0;
    end if;
    if v_commission_type = 'percent' then
      v_commission := round(v_amount * v_commission_value / 100, 2);
    elsif v_commission_type = 'fixed' then
      v_commission := least(v_amount, v_commission_value);
    end if;
  end if;

  v_invoice_number := 'MF-' || to_char(clock_timestamp(),'YYYYMMDDHH24MISSMS') || '-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));
  insert into commercial.invoices(
    invoice_number, tenant_id, license_id, reseller_id, source_type,
    collection_mode_snapshot, currency, amount, commission_type_snapshot,
    commission_value_snapshot, reseller_commission_amount, maaref_due_amount,
    due_at, issued_by, terms_snapshot
  ) values (
    v_invoice_number, v_license.tenant_id, v_license.id, v_license.reseller_id,
    v_tenant.source_type, v_mode, v_currency, v_amount, v_commission_type,
    v_commission_value, v_commission, v_amount-v_commission,
    p_due_at, auth.uid(),
    pg_catalog.jsonb_build_object(
      'license_price',v_license.purchased_price,
      'collection_mode_snapshot',v_mode,
      'commission_type',v_commission_type,
      'commission_value',v_commission_value,
      'commission_amount',v_commission
    )
  ) returning id into v_invoice_id;

  insert into commercial.financial_ledger(
    invoice_id,reseller_id,tenant_id,event_type,amount,currency,actor_user_id,metadata
  ) values (
    v_invoice_id,v_license.reseller_id,v_license.tenant_id,'invoice_issued',
    v_amount,v_currency,auth.uid(),pg_catalog.jsonb_build_object('invoice_number',v_invoice_number,'collection_mode',v_mode)
  );
  return v_invoice_id;
end;
$$;

create or replace function public.commercial_reseller_report_collection(
  p_invoice_id uuid,
  p_amount numeric,
  p_payment_reference text default null,
  p_note text default null
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  v_reseller_id uuid;
  v_invoice commercial.invoices%rowtype;
  v_report_id uuid;
  v_total_reported numeric(12,2);
begin
  if auth.uid() is null then raise exception 'authentication required' using errcode = '42501'; end if;
  select r.id into v_reseller_id from commercial.resellers r
  where r.owner_user_id = auth.uid() and r.status = 'active'
  order by r.created_at desc limit 1;
  if v_reseller_id is null then raise exception 'active reseller account required' using errcode = '42501'; end if;

  select * into v_invoice from commercial.invoices
  where id = p_invoice_id and reseller_id = v_reseller_id for update;
  if not found then raise exception 'invoice not found for this reseller' using errcode = '42501'; end if;
  if v_invoice.collection_mode_snapshot <> 'reseller' then
    raise exception 'only reseller-collected invoices can be reported by the reseller' using errcode = '42501';
  end if;
  if v_invoice.status = 'void' then raise exception 'void invoice cannot receive a collection report' using errcode = '22023'; end if;
  if p_amount is null or p_amount <= 0 or p_amount > v_invoice.amount then
    raise exception 'reported amount must be positive and cannot exceed invoice amount' using errcode = '22023';
  end if;

  select coalesce(sum(cr.reported_amount),0) into v_total_reported
  from commercial.collection_reports cr
  where cr.invoice_id = p_invoice_id and cr.status in ('reported','verified');
  if v_total_reported + p_amount > v_invoice.amount then
    raise exception 'reported collections exceed invoice amount' using errcode = '22023';
  end if;

  insert into commercial.collection_reports(
    invoice_id,reseller_id,reported_amount,currency,payment_reference,report_note,reported_by
  ) values (
    p_invoice_id,v_reseller_id,round(p_amount,2),v_invoice.currency,
    nullif(btrim(coalesce(p_payment_reference,'')), ''),
    nullif(btrim(coalesce(p_note,'')), ''),auth.uid()
  ) returning id into v_report_id;

  insert into commercial.financial_ledger(
    invoice_id,reseller_id,tenant_id,event_type,amount,currency,actor_user_id,reference_id,metadata
  ) values (
    p_invoice_id,v_reseller_id,v_invoice.tenant_id,'reseller_collection_reported',
    round(p_amount,2),v_invoice.currency,auth.uid(),v_report_id,
    pg_catalog.jsonb_build_object('verified',false)
  );
  return v_report_id;
end;
$$;

create or replace function public.commercial_owner_review_collection_report(
  p_report_id uuid,
  p_decision text,
  p_note text default null
)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  v_report commercial.collection_reports%rowtype;
  v_invoice commercial.invoices%rowtype;
  v_confirmed numeric(12,2);
begin
  if not private.is_platform_admin() then raise exception 'platform owner permission required' using errcode = '42501'; end if;
  if p_decision not in ('verify','reject') then raise exception 'decision must be verify or reject' using errcode = '22023'; end if;

  select * into v_report from commercial.collection_reports where id = p_report_id for update;
  if not found or v_report.status <> 'reported' then raise exception 'pending collection report not found' using errcode = '22023'; end if;
  select * into v_invoice from commercial.invoices where id = v_report.invoice_id for update;

  update commercial.collection_reports set
    status = case when p_decision = 'verify' then 'verified' else 'rejected' end,
    reviewed_by = auth.uid(), reviewed_at = now(),
    review_note = nullif(btrim(coalesce(p_note,'')), '')
  where id = p_report_id;

  if p_decision = 'verify' then
    select coalesce(sum(reported_amount),0) into v_confirmed
    from commercial.collection_reports where invoice_id = v_invoice.id and status = 'verified';
    update commercial.invoices set
      status = case when v_confirmed >= amount then 'paid' when v_confirmed > 0 then 'partially_paid' else status end
    where id = v_invoice.id;
  end if;

  insert into commercial.financial_ledger(
    invoice_id,reseller_id,tenant_id,event_type,amount,currency,actor_user_id,reference_id,metadata
  ) values (
    v_invoice.id,v_invoice.reseller_id,v_invoice.tenant_id,
    case when p_decision = 'verify' then 'reseller_collection_verified' else 'collection_report_rejected' end,
    case when p_decision = 'verify' then v_report.reported_amount else -v_report.reported_amount end,
    v_invoice.currency,auth.uid(),p_report_id,
    pg_catalog.jsonb_build_object('review_note',p_note)
  );
end;
$$;

create or replace function public.commercial_owner_confirm_central_payment(
  p_invoice_id uuid,
  p_amount numeric,
  p_payment_reference text default null
)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  v_invoice commercial.invoices%rowtype;
  v_paid numeric(12,2);
begin
  if not private.is_platform_admin() then raise exception 'platform owner permission required' using errcode = '42501'; end if;
  select * into v_invoice from commercial.invoices where id = p_invoice_id for update;
  if not found or v_invoice.status = 'void' then raise exception 'valid invoice not found' using errcode = '22023'; end if;
  if v_invoice.collection_mode_snapshot not in ('central','direct') then
    raise exception 'central payment confirmation is not valid for reseller-collected invoices' using errcode = '22023';
  end if;
  if p_amount is null or p_amount <= 0 then raise exception 'payment amount must be positive' using errcode = '22023'; end if;

  select coalesce(sum(case when event_type = 'central_payment_confirmed' then amount else 0 end),0)
    into v_paid from commercial.financial_ledger where invoice_id = p_invoice_id;
  if v_paid + p_amount > v_invoice.amount then raise exception 'confirmed payment exceeds invoice amount' using errcode = '22023'; end if;

  insert into commercial.financial_ledger(
    invoice_id,reseller_id,tenant_id,event_type,amount,currency,actor_user_id,metadata
  ) values (
    p_invoice_id,v_invoice.reseller_id,v_invoice.tenant_id,'central_payment_confirmed',
    round(p_amount,2),v_invoice.currency,auth.uid(),
    pg_catalog.jsonb_build_object('payment_reference',p_payment_reference)
  );

  update commercial.invoices set
    status = case when v_paid + p_amount >= amount then 'paid' else 'partially_paid' end
  where id = p_invoice_id;
end;
$$;

create or replace function public.commercial_reseller_report_remittance(
  p_invoice_id uuid,
  p_amount numeric,
  p_payment_reference text default null
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  v_reseller_id uuid;
  v_invoice commercial.invoices%rowtype;
  v_report_id uuid;
  v_reported numeric(12,2);
begin
  if auth.uid() is null then raise exception 'authentication required' using errcode = '42501'; end if;
  select r.id into v_reseller_id from commercial.resellers r
  where r.owner_user_id = auth.uid() and r.status = 'active'
  order by r.created_at desc limit 1;
  if v_reseller_id is null then raise exception 'active reseller account required' using errcode = '42501'; end if;
  select * into v_invoice from commercial.invoices
  where id = p_invoice_id and reseller_id = v_reseller_id for update;
  if not found or v_invoice.collection_mode_snapshot <> 'reseller' then
    raise exception 'reseller-collected invoice not found' using errcode = '42501';
  end if;
  if p_amount is null or p_amount <= 0 then raise exception 'remittance amount must be positive' using errcode = '22023'; end if;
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
$$;

create or replace function public.commercial_owner_review_remittance(
  p_settlement_id uuid,
  p_decision text,
  p_note text default null
)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  v_settlement commercial.settlement_records%rowtype;
  v_invoice commercial.invoices%rowtype;
  v_confirmed numeric(12,2);
begin
  if not private.is_platform_admin() then raise exception 'platform owner permission required' using errcode = '42501'; end if;
  if p_decision not in ('confirm','reject') then raise exception 'decision must be confirm or reject' using errcode = '22023'; end if;
  select * into v_settlement from commercial.settlement_records where id = p_settlement_id for update;
  if not found or v_settlement.status <> 'pending' then raise exception 'pending settlement not found' using errcode = '22023'; end if;
  select * into v_invoice from commercial.invoices where id = v_settlement.invoice_id for update;

  update commercial.settlement_records set
    status = case when p_decision = 'confirm' then 'confirmed' else 'rejected' end,
    confirmed_by = auth.uid(), confirmed_at = now(),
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
$$;

revoke all on function public.commercial_owner_set_reseller_financial_terms(uuid,text,numeric,text) from public, anon, authenticated;
revoke all on function public.commercial_owner_issue_invoice(uuid,numeric,timestamptz) from public, anon, authenticated;
revoke all on function public.commercial_reseller_report_collection(uuid,numeric,text,text) from public, anon, authenticated;
revoke all on function public.commercial_owner_review_collection_report(uuid,text,text) from public, anon, authenticated;
revoke all on function public.commercial_owner_confirm_central_payment(uuid,numeric,text) from public, anon, authenticated;
revoke all on function public.commercial_reseller_report_remittance(uuid,numeric,text) from public, anon, authenticated;
revoke all on function public.commercial_owner_review_remittance(uuid,text,text) from public, anon, authenticated;

grant execute on function public.commercial_owner_set_reseller_financial_terms(uuid,text,numeric,text) to authenticated;
grant execute on function public.commercial_owner_issue_invoice(uuid,numeric,timestamptz) to authenticated;
grant execute on function public.commercial_reseller_report_collection(uuid,numeric,text,text) to authenticated;
grant execute on function public.commercial_owner_review_collection_report(uuid,text,text) to authenticated;
grant execute on function public.commercial_owner_confirm_central_payment(uuid,numeric,text) to authenticated;
grant execute on function public.commercial_reseller_report_remittance(uuid,numeric,text) to authenticated;
grant execute on function public.commercial_owner_review_remittance(uuid,text,text) to authenticated;

commit;
