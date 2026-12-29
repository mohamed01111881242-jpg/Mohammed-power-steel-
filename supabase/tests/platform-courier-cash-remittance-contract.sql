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
  if not (select relrowsecurity from pg_class where oid='public.platform_courier_remittance_obligations'::regclass) then
    raise exception 'obligation RLS must be enabled';
  end if;
  if not (select relrowsecurity from pg_class where oid='public.platform_courier_remittance_receipts'::regclass) then
    raise exception 'receipt RLS must be enabled';
  end if;
  if not (select relrowsecurity from pg_class where oid='public.platform_courier_remittance_allocations'::regclass) then
    raise exception 'allocation RLS must be enabled';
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

  -- RPCs must exist only after the proposal SQL has been applied to this disposable database.
  if to_regprocedure('public.record_platform_courier_collection(uuid,text,bigint,bigint,bigint,bigint,text,text)') is null
     or to_regprocedure('public.verify_platform_courier_collection(uuid,text,text)') is null
     or to_regprocedure('public.assess_platform_courier_remittance(uuid,text)') is null
     or to_regprocedure('public.post_platform_courier_remittance_receipt(uuid,text,jsonb,text,text)') is null
     or to_regprocedure('public.reverse_platform_courier_remittance_receipt(uuid,text,text)') is null
     or to_regprocedure('public.reverse_platform_courier_remittance_obligation(uuid,bigint,text,text)') is null then
    raise exception 'One or more remittance RPCs are missing';
  end if;

  if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where n.nspname='public' and p.proname in (
        'record_platform_courier_collection','verify_platform_courier_collection',
        'assess_platform_courier_remittance','post_platform_courier_remittance_receipt',
        'reverse_platform_courier_remittance_receipt','reverse_platform_courier_remittance_obligation')
      and p.prosecdef) <> 6 then
    raise exception 'All remittance RPCs must be SECURITY DEFINER and permission-checked';
  end if;

  if has_function_privilege('anon','public.record_platform_courier_collection(uuid,text,bigint,bigint,bigint,bigint,text,text)','execute')
     or has_function_privilege('anon','public.post_platform_courier_remittance_receipt(uuid,text,jsonb,text,text)','execute')
     or has_function_privilege('anon','public.record_my_platform_courier_collection_from_snapshot(uuid,bigint,bigint,bigint,text,text)','execute')
     or has_function_privilege('authenticated','public.record_platform_courier_collection(uuid,text,bigint,bigint,bigint,bigint,text,text)','execute')
     or not has_function_privilege('authenticated','public.record_my_platform_courier_collection_from_snapshot(uuid,bigint,bigint,bigint,text,text)','execute') then
    raise exception 'Internal collection RPC must be inaccessible; only the snapshot-derived courier entrypoint may be executed';
  end if;

  if not exists (
    select 1 from pg_proc
    where oid='public.record_my_platform_courier_collection_from_snapshot(uuid,bigint,bigint,bigint,text,text)'::regprocedure
      and prosecdef
  ) then
    raise exception 'Snapshot-derived courier collection entrypoint must be SECURITY DEFINER';
  end if;

  -- The schema must not grant direct client access.
  if has_table_privilege('authenticated','public.platform_courier_collection_events','select')
     or has_table_privilege('authenticated','public.platform_courier_collection_events','insert')
     or has_table_privilege('authenticated','public.platform_courier_collection_events','update')
     or has_table_privilege('authenticated','public.platform_courier_collection_events','delete')
     or has_table_privilege('authenticated','public.platform_courier_remittance_obligations','select')
     or has_table_privilege('authenticated','public.platform_courier_remittance_obligations','insert')
     or has_table_privilege('authenticated','public.platform_courier_remittance_obligations','update')
     or has_table_privilege('authenticated','public.platform_courier_remittance_obligations','delete')
     or has_table_privilege('authenticated','public.platform_courier_remittance_receipts','select')
     or has_table_privilege('authenticated','public.platform_courier_remittance_receipts','insert')
     or has_table_privilege('authenticated','public.platform_courier_remittance_receipts','update')
     or has_table_privilege('authenticated','public.platform_courier_remittance_receipts','delete')
     or has_table_privilege('authenticated','public.platform_courier_remittance_allocations','select')
     or has_table_privilege('authenticated','public.platform_courier_remittance_allocations','insert')
     or has_table_privilege('authenticated','public.platform_courier_remittance_allocations','update')
     or has_table_privilege('authenticated','public.platform_courier_remittance_allocations','delete')
     or has_table_privilege('authenticated','public.platform_courier_remittance_reversals','select')
     or has_table_privilege('authenticated','public.platform_courier_remittance_reversals','insert')
     or has_table_privilege('authenticated','public.platform_courier_remittance_reversals','update')
     or has_table_privilege('authenticated','public.platform_courier_remittance_reversals','delete') then
    raise exception 'authenticated role must not directly access financial tables';
  end if;

  raise notice 'PASS: platform courier collection/remittance schema contract checks';
end $$;

rollback;
