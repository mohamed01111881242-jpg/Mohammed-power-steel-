-- Disposable isolated-PostgreSQL contract tests for platform courier cash/remittance schema.
-- Run only after restoring the reviewed project schema and applying proposal files in a disposable DB.
-- This script is intentionally a fixture specification; it must not be run on production.

begin;

do $$
declare
  v_checks integer := 0;
begin
  -- Required tables and safety posture.
  if to_regclass('public.platform_courier_collection_events') is null then
    raise exception 'collection events table missing';
  end if;
  if to_regclass('public.platform_courier_remittance_obligations') is null then
    raise exception 'remittance obligations table missing';
  end if;
  if to_regclass('public.platform_courier_remittance_receipts') is null then
    raise exception 'remittance receipts table missing';
  end if;
  if to_regclass('public.platform_courier_remittance_allocations') is null then
    raise exception 'remittance allocations table missing';
  end if;
  if to_regclass('public.platform_courier_remittance_reversals') is null then
    raise exception 'remittance reversals table missing';
  end if;

  if not (select relrowsecurity from pg_class where oid='public.platform_courier_collection_events'::regclass) then
    raise exception 'collection events RLS must be enabled';
  end if;
  if not (select relrowsecurity from pg_class where oid='public.platform_courier_remittance_receipts'::regclass) then
    raise exception 'receipt RLS must be enabled';
  end if;
  if not (select relrowsecurity from pg_class where oid='public.platform_courier_remittance_reversals'::regclass) then
    raise exception 'reversal RLS must be enabled';
  end if;
  if not exists (select 1 from pg_trigger where tgname='trg_guard_platform_courier_receipt_history' and not tgisinternal) then
    raise exception 'receipt append-only guard missing';
  end if;
  if not exists (select 1 from pg_trigger where tgname='trg_guard_platform_courier_collection_history' and not tgisinternal) then
    raise exception 'collection verification transition guard missing';
  end if;

  -- Payment method constraints must reject non-cash cash amounts.
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.platform_courier_collection_events'::regclass
      and pg_get_constraintdef(oid) ilike '%payment_method = ''cash''%'
  ) then
    raise exception 'cash-only collection constraint missing';
  end if;

  -- Duplicate posting guards must be backed by unique idempotency keys.
  if not exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='platform_courier_collection_events'
      and indexdef ilike '%unique%' and indexdef ilike '%(idempotency_key)%'
  ) then raise exception 'collection idempotency unique index missing'; end if;

  if not exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='platform_courier_remittance_receipts'
      and indexdef ilike '%(idempotency_key)%'
  ) then raise exception 'receipt idempotency unique index missing'; end if;

  -- The schema must not grant direct client access.
  if has_table_privilege('authenticated','public.platform_courier_collection_events','select')
     or has_table_privilege('authenticated','public.platform_courier_remittance_receipts','insert') then
    raise exception 'authenticated role must not directly access financial tables';
  end if;

  raise notice 'PASS: platform courier collection/remittance schema contract checks';
end $$;

rollback;
