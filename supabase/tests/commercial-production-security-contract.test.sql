-- Commercial schema/RPC security contract checks.
-- Run only against a disposable PostgreSQL database after a full migration replay.
\set ON_ERROR_STOP on
begin;

do $$
declare
  v_bad text[];
  v_def text;
  v_table_count integer;
begin
  select count(*)::integer into v_table_count
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='commercial' and c.relkind in ('r','p');
  if v_table_count < 26 then
    raise exception 'Commercial migration baseline is incomplete: expected at least 26 tables, found %',v_table_count;
  end if;

  -- Commercial tables are deliberately RPC-only: RLS is on, and direct table
  -- access is denied to client roles. Do not add broad policies as a workaround.
  select array_agg(format('%I.%I',n.nspname,c.relname) order by c.relname)
    into v_bad
  from pg_class c
  join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='commercial' and c.relkind in ('r','p')
    and not c.relrowsecurity;
  if v_bad is not null then
    raise exception 'Commercial tables missing RLS: %',v_bad;
  end if;

  if exists(select 1 from pg_policies where schemaname='commercial') then
    raise exception 'Unexpected direct commercial table policies: RPC-only boundary changed';
  end if;

  select array_agg(format('%I.%I -> %s (%s)',table_schema,table_name,grantee,privilege_type))
    into v_bad
  from information_schema.table_privileges
  where table_schema='commercial'
    and grantee in ('anon','authenticated','PUBLIC');
  if v_bad is not null then
    raise exception 'Client roles have direct commercial table grants: %',v_bad;
  end if;

  -- SECURITY DEFINER RPCs must use a pinned empty search_path, and none may
  -- be callable by anon or PUBLIC. The public storefront is the sole anon exception.
  select array_agg(p.proname order by p.proname)
    into v_bad
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname like 'commercial_%'
    and p.prosecdef
    and not coalesce(p.proconfig, array[]::text[]) @> array['search_path=""']::text[];
  if v_bad is not null then
    raise exception 'Commercial SECURITY DEFINER RPCs missing pinned empty search_path: %',v_bad;
  end if;

  select array_agg(p.proname order by p.proname)
    into v_bad
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname like 'commercial_%'
    and p.proname <> 'commercial_public_tenant_storefront'
    and has_function_privilege('anon',p.oid,'EXECUTE');
  if v_bad is not null then
    raise exception 'Commercial RPCs unexpectedly executable by anon: %',v_bad;
  end if;

  if exists(
    select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
    where n.nspname='public' and p.proname like 'commercial_%'
      and a.grantee=0 and a.privilege_type='EXECUTE'
  ) then
    raise exception 'PUBLIC has EXECUTE on a commercial RPC';
  end if;

  -- Only the verified, publication-gated tenant storefront may be public.
  if not has_function_privilege('anon','public.commercial_public_tenant_storefront(text,text)','EXECUTE') then
    raise exception 'Public tenant storefront must remain executable by anon';
  end if;
  select lower(pg_get_functiondef('public.commercial_public_tenant_storefront(text,text)'::regprocedure))
    into v_def;
  if position('public_enabled' in v_def)=0 or position('verified' in v_def)=0 then
    raise exception 'Public storefront must enforce publication and domain verification';
  end if;

  -- Tenant branch quota check must be serialized by locking the tenant row,
  -- not only the caller membership row.
  select lower(pg_get_functiondef('public.commercial_tenant_create_branch(uuid,uuid,text,text,text)'::regprocedure))
    into v_def;
  if position('from commercial.business_tenants t where t.id=p_tenant_id for update' in v_def)=0
     or position('tenant.manage_branches' in v_def)=0 then
    raise exception 'Branch creation is missing tenant-row quota serialization or delegated branch permission';
  end if;

  -- Reseller onboarding must serialize quotas and must not fall back to an older
  -- grant after the latest applicable grant has been revoked.
  select lower(pg_get_functiondef('public.commercial_reseller_create_tenant_with_license(uuid,uuid,uuid,uuid,numeric,text,text,text,timestamp with time zone,timestamp with time zone,timestamp with time zone)'::regprocedure))
    into v_def;
  if position('pg_advisory_xact_lock' in v_def)=0
     or position('v_grant_revoked_at is not null' in v_def)=0 then
    raise exception 'Reseller onboarding is missing quota serialization or latest-grant revocation guard';
  end if;

  -- Support staff assignment must be scoped to the case's tenant/reseller.
  select lower(pg_get_functiondef('public.commercial_support_list_staff(uuid)'::regprocedure))
    into v_def;
  if position('commercial_support_can_access_case' in v_def)=0
     or position('scope_type' in v_def)=0
     or position('scope_id' in v_def)=0 then
    raise exception 'Support staff roster is missing case and target-scope checks';
  end if;

  -- Assisted access is requested only by authorized support staff and decided
  -- by the tenant owner/admin; approval is time-limited.
  select lower(pg_get_functiondef('public.commercial_support_request_assist(uuid,text)'::regprocedure))
    into v_def;
  if position('request_assist' in v_def)=0 or position('support_level>=2' in v_def)=0
     or position('commercial_support_can_access_case' in v_def)=0 then
    raise exception 'Support assist request is missing L2/L3 and case-scope checks';
  end if;
  select lower(pg_get_functiondef('public.commercial_support_decide_assist(uuid,boolean)'::regprocedure))
    into v_def;
  if position('tenant_memberships' in v_def)=0
     or position('member_role in (''owner'',''admin'')' in v_def)=0
     or position('interval ''30 minutes''' in v_def)=0 then
    raise exception 'Support assist decision is missing tenant owner/admin consent or expiry';
  end if;

  -- The legacy non-period invoice RPC must stay revoked; the period-aware RPC
  -- is the only authenticated billing entry point.
  if has_function_privilege('authenticated','public.commercial_owner_issue_invoice(uuid,numeric,timestamp with time zone)','EXECUTE') then
    raise exception 'Legacy invoice RPC bypasses billing-period deduplication';
  end if;
  if not has_function_privilege('authenticated','public.commercial_owner_issue_invoice_for_period(uuid,date,date,numeric,timestamp with time zone)','EXECUTE') then
    raise exception 'Period-aware invoice RPC is not available to authenticated owner flow';
  end if;

  if not exists(
    select 1 from pg_trigger t
    join pg_class c on c.oid=t.tgrelid
    join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='commercial' and c.relname='financial_ledger'
      and t.tgname='commercial_financial_ledger_immutable' and not t.tgisinternal
  ) then
    raise exception 'Append-only financial ledger trigger is missing';
  end if;
end;
$$;

rollback;
