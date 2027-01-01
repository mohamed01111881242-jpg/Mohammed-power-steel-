-- Finance terms history and scoped finance dashboard RPCs.
-- Feature branch only; do not apply to production without isolated tests.

begin;

create table if not exists commercial.reseller_financial_terms_history (
  id bigint generated always as identity primary key,
  reseller_id uuid not null references commercial.resellers(id) on delete restrict,
  commission_type text not null check (commission_type in ('none','percent','fixed')),
  commission_value numeric(12,2) not null check (commission_value >= 0),
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  effective_from timestamptz not null,
  actor_user_id uuid references auth.users(id) on delete set null,
  recorded_at timestamptz not null default now()
);
alter table commercial.reseller_financial_terms_history enable row level security;

create or replace function commercial.capture_reseller_financial_terms_history()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  insert into commercial.reseller_financial_terms_history(
    reseller_id,commission_type,commission_value,currency,effective_from,actor_user_id
  ) values (
    new.reseller_id,new.commission_type,new.commission_value,new.currency,new.effective_from,new.updated_by
  );
  return new;
end;
$$;
revoke all on function commercial.capture_reseller_financial_terms_history() from public, anon, authenticated;
drop trigger if exists commercial_reseller_financial_terms_history on commercial.reseller_financial_terms;
create trigger commercial_reseller_financial_terms_history
after insert or update on commercial.reseller_financial_terms
for each row execute function commercial.capture_reseller_financial_terms_history();

create or replace function commercial.prevent_financial_history_mutation()
returns trigger language plpgsql set search_path = pg_catalog
as $$
begin
  raise exception 'commercial financial history is append-only';
end;
$$;
revoke all on function commercial.prevent_financial_history_mutation() from public, anon, authenticated;
drop trigger if exists commercial_financial_terms_history_immutable on commercial.reseller_financial_terms_history;
create trigger commercial_financial_terms_history_immutable
before update or delete on commercial.reseller_financial_terms_history
for each row execute function commercial.prevent_financial_history_mutation();

create or replace function public.commercial_owner_financial_dashboard()
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  select pg_catalog.jsonb_build_object(
    'invoices',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id',i.id,'invoice_number',i.invoice_number,'tenant_id',i.tenant_id,
        'tenant_name',t.display_name,'reseller_id',i.reseller_id,'source_type',i.source_type,
        'collection_mode_snapshot',i.collection_mode_snapshot,'amount',i.amount,
        'currency',i.currency,'commission_amount',i.reseller_commission_amount,
        'maaref_due_amount',i.maaref_due_amount,'billing_period_start',i.billing_period_start,'billing_period_end',i.billing_period_end,'status',i.status,
        'issued_at',i.issued_at,'due_at',i.due_at
      ) order by i.issued_at desc) from commercial.invoices i
      join commercial.business_tenants t on t.id=i.tenant_id
    ),'[]'::jsonb),
    'collection_reports',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id',cr.id,'invoice_id',cr.invoice_id,'invoice_number',i.invoice_number,
        'reseller_id',cr.reseller_id,'amount',cr.reported_amount,'currency',cr.currency,
        'status',cr.status,'reported_at',cr.reported_at,'review_note',cr.review_note
      ) order by cr.reported_at desc) from commercial.collection_reports cr
      join commercial.invoices i on i.id=cr.invoice_id
    ),'[]'::jsonb),
    'settlements',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id',s.id,'invoice_id',s.invoice_id,'invoice_number',i.invoice_number,
        'reseller_id',s.reseller_id,'amount',s.amount,'currency',s.currency,
        'status',s.status,'payment_reference',s.payment_reference,'created_at',s.created_at,
        'review_note',s.review_note
      ) order by s.created_at desc) from commercial.settlement_records s
      join commercial.invoices i on i.id=s.invoice_id
    ),'[]'::jsonb),
    'ledger',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id',fl.id,'invoice_id',fl.invoice_id,'reseller_id',fl.reseller_id,
        'tenant_id',fl.tenant_id,'event_type',fl.event_type,'amount',fl.amount,
        'currency',fl.currency,'occurred_at',fl.occurred_at,'reference_id',fl.reference_id
      ) order by fl.occurred_at desc) from commercial.financial_ledger fl
    ),'[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$$;

create or replace function public.commercial_reseller_financial_dashboard()
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_reseller_id uuid; v_result jsonb;
begin
  if auth.uid() is null then raise exception 'authentication required' using errcode = '42501'; end if;
  select r.id into v_reseller_id
  from commercial.resellers r
  where r.owner_user_id=auth.uid()
  order by case r.status when 'active' then 0 when 'pending' then 1 when 'suspended' then 2 else 3 end,
           r.created_at desc limit 1;
  if v_reseller_id is null then raise exception 'reseller account not found' using errcode = '42501'; end if;

  select pg_catalog.jsonb_build_object(
    'invoices',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id',i.id,'invoice_number',i.invoice_number,'tenant_id',i.tenant_id,
        'tenant_name',t.display_name,'collection_mode_snapshot',i.collection_mode_snapshot,
        'amount',i.amount,'currency',i.currency,'commission_amount',i.reseller_commission_amount,
        'maaref_due_amount',i.maaref_due_amount,'status',i.status,'issued_at',i.issued_at,'due_at',i.due_at
      ) order by i.issued_at desc)
      from commercial.invoices i join commercial.business_tenants t on t.id=i.tenant_id
      where i.reseller_id=v_reseller_id
    ),'[]'::jsonb),
    'collection_reports',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id',cr.id,'invoice_id',cr.invoice_id,'amount',cr.reported_amount,
        'currency',cr.currency,'status',cr.status,'reported_at',cr.reported_at,
        'review_note',cr.review_note
      ) order by cr.reported_at desc)
      from commercial.collection_reports cr where cr.reseller_id=v_reseller_id
    ),'[]'::jsonb),
    'settlements',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id',s.id,'invoice_id',s.invoice_id,'amount',s.amount,'currency',s.currency,
        'status',s.status,'payment_reference',s.payment_reference,'created_at',s.created_at,
        'review_note',s.review_note
      ) order by s.created_at desc)
      from commercial.settlement_records s where s.reseller_id=v_reseller_id
    ),'[]'::jsonb),
    'ledger',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id',fl.id,'invoice_id',fl.invoice_id,'event_type',fl.event_type,
        'amount',fl.amount,'currency',fl.currency,'occurred_at',fl.occurred_at,
        'reference_id',fl.reference_id
      ) order by fl.occurred_at desc)
      from commercial.financial_ledger fl where fl.reseller_id=v_reseller_id
    ),'[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$$;

revoke all on function public.commercial_owner_financial_dashboard() from public, anon, authenticated;
revoke all on function public.commercial_reseller_financial_dashboard() from public, anon, authenticated;
grant execute on function public.commercial_owner_financial_dashboard() to authenticated;
grant execute on function public.commercial_reseller_financial_dashboard() to authenticated;

commit;
