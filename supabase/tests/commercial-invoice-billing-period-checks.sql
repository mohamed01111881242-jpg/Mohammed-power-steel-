-- Structural assertions for period-based invoice issuance.
-- Run only against an isolated database after applying commercial migrations in order.

do $$
declare
  v_def text;
  v_index_def text;
begin
  if not exists (
    select 1 from information_schema.columns
    where table_schema='commercial' and table_name='invoices'
      and column_name='billing_period_start' and data_type='date'
  ) or not exists (
    select 1 from information_schema.columns
    where table_schema='commercial' and table_name='invoices'
      and column_name='billing_period_end' and data_type='date'
  ) then
    raise exception 'invoice billing period columns are missing';
  end if;

  select pg_get_indexdef(indexrelid) into v_index_def
  from pg_index
  where indexrelid='commercial.commercial_invoice_license_period_unique'::regclass;
  if v_index_def not like '%(license_id, billing_period_start, billing_period_end)%'
     or v_index_def not like '%status <> ''void''%' then
    raise exception 'active invoice period unique index is missing or malformed';
  end if;

  select pg_get_functiondef(
    'public.commercial_owner_issue_invoice_for_period(uuid,date,date,numeric,timestamp with time zone)'::regprocedure
  ) into v_def;
  if v_def not like '%private.is_platform_admin()%'
     or v_def not like '%p_period_start%'
     or v_def not like '%p_period_end%'
     or v_def not like '%billing_period_start%'
     or v_def not like '%billing_period_end%'
     or v_def not like '%23505%' then
    raise exception 'period invoice RPC is missing owner checks, period validation or duplicate protection';
  end if;

  -- Owner RPCs are intentionally callable by authenticated sessions so the
  -- platform-owner guard can authorize administrators. They must never be
  -- callable by anon or PUBLIC, and must remain SECURITY DEFINER with an
  -- empty search_path plus an explicit platform-owner check.
  if has_function_privilege('anon',
    'public.commercial_owner_issue_invoice_for_period(uuid,date,date,numeric,timestamp with time zone)','EXECUTE')
     or has_function_privilege('anon',
    'public.commercial_owner_issue_invoice(uuid,numeric,timestamp with time zone)','EXECUTE') then
    raise exception 'anonymous invoice issuance RPC remains exposed';
  end if;

  if not exists (
    select 1 from pg_proc p
    where p.oid='public.commercial_owner_issue_invoice(uuid,numeric,timestamp with time zone)'::regprocedure
      and p.prosecdef
      and p.proconfig @> array['search_path=""']::text[]
      and position('private.is_platform_admin()' in pg_get_functiondef(p.oid))>0
  ) then
    raise exception 'legacy invoice RPC must retain SECURITY DEFINER, empty search_path and platform-owner guard';
  end if;

  if not has_function_privilege('authenticated',
    'public.commercial_owner_issue_invoice_for_period(uuid,date,date,numeric,timestamp with time zone)','EXECUTE')
     or not has_function_privilege('authenticated',
    'public.commercial_owner_issue_invoice(uuid,numeric,timestamp with time zone)','EXECUTE') then
    raise exception 'authenticated owner-guarded invoice RPC grants are missing';
  end if;

  if exists (
    select 1 from pg_proc p
    cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
    where p.oid in (
      'public.commercial_owner_issue_invoice_for_period(uuid,date,date,numeric,timestamp with time zone)'::regprocedure,
      'public.commercial_owner_issue_invoice(uuid,numeric,timestamp with time zone)'::regprocedure
    ) and a.grantee=0 and a.privilege_type='EXECUTE'
  ) then
    raise exception 'PUBLIC execute is forbidden for invoice issuance RPCs';
  end if;
end;
$$;
