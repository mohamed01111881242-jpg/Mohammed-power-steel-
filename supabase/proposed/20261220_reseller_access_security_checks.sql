-- Read-only structural security checks for the commercial reseller boundary.
-- Run only after the complete feature-branch migration chain on an isolated PostgreSQL database.
-- This file intentionally creates/changes nothing. Commercial tables remain RPC-only:
-- RLS is enabled, direct anon/authenticated table privileges are absent, and no permissive
-- table policies are added. SECURITY DEFINER RPCs are the only approved data access path.

do $$
declare
  v_table text;
  v_oid regprocedure;
  v_sig text;
  v_public_exec boolean;
  v_anon_exec boolean;
  v_auth_exec boolean;
  v_expected_tables text[] := array[
    'resellers','reseller_product_grants','business_tenants','tenant_memberships',
    'tenant_licenses','reseller_financial_terms','reseller_financial_terms_history',
    'invoices','collection_reports','settlement_records','financial_ledger','audit_log'
  ];
  v_rpc_signatures text[] := array[
    'commercial_owner_create_reseller(uuid,text,text,timestamptz,timestamptz)',
    'commercial_owner_set_reseller_status(uuid,text)',
    'commercial_owner_set_reseller_collection_mode(uuid,text)',
    'commercial_owner_update_reseller_contract(uuid,text,timestamptz,timestamptz)',
    'commercial_owner_grant_reseller_product(uuid,uuid,integer,numeric,boolean,timestamptz,timestamptz)',
    'commercial_owner_replace_reseller_product_grant(uuid,integer,numeric,boolean,timestamptz,timestamptz)',
    'commercial_owner_revoke_reseller_product_grant(uuid,text)',
    'commercial_reseller_access()',
    'commercial_reseller_dashboard()',
    'commercial_reseller_create_tenant_with_license(text,uuid,uuid,uuid,numeric,text,text,text,timestamptz,timestamptz,timestamptz)',
    'commercial_owner_set_reseller_financial_terms(uuid,text,numeric,text)',
    'commercial_owner_issue_invoice(uuid,numeric,timestamptz)',
    'commercial_reseller_report_collection(uuid,numeric,text,text)',
    'commercial_owner_review_collection_report(uuid,text,text)',
    'commercial_owner_confirm_central_payment(uuid,numeric,text)',
    'commercial_reseller_report_remittance(uuid,numeric,text)',
    'commercial_owner_review_remittance(uuid,text,text)',
    'commercial_owner_financial_dashboard()',
    'commercial_reseller_financial_dashboard()'
  ];
begin
  foreach v_table in array v_expected_tables loop
    if to_regclass('commercial.'||v_table) is null then
      raise exception 'required commercial table missing: commercial.%',v_table;
    end if;
    if not exists (
      select 1 from pg_class c
      where c.oid=to_regclass('commercial.'||v_table) and c.relrowsecurity
    ) then
      raise exception 'RLS is not enabled on commercial.%',v_table;
    end if;
    if has_table_privilege('anon',to_regclass('commercial.'||v_table),'SELECT')
       or has_table_privilege('anon',to_regclass('commercial.'||v_table),'INSERT')
       or has_table_privilege('anon',to_regclass('commercial.'||v_table),'UPDATE')
       or has_table_privilege('anon',to_regclass('commercial.'||v_table),'DELETE')
       or has_table_privilege('authenticated',to_regclass('commercial.'||v_table),'SELECT')
       or has_table_privilege('authenticated',to_regclass('commercial.'||v_table),'INSERT')
       or has_table_privilege('authenticated',to_regclass('commercial.'||v_table),'UPDATE')
       or has_table_privilege('authenticated',to_regclass('commercial.'||v_table),'DELETE') then
      raise exception 'direct table privileges are forbidden on commercial.%',v_table;
    end if;
    if exists (
      select 1 from pg_policies p
      where p.schemaname='commercial' and p.tablename=v_table
    ) then
      raise exception 'unexpected direct table policy on commercial.%; retain RPC-only access unless a separately reviewed policy is approved',v_table;
    end if;
  end loop;

  foreach v_sig in array v_rpc_signatures loop
    v_oid:=to_regprocedure('public.'||v_sig);
    if v_oid is null then
      raise exception 'required reseller RPC missing: public.%',v_sig;
    end if;
    select
      exists(select 1 from aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where a.grantee=0 and a.privilege_type='EXECUTE'),
      has_function_privilege('anon',p.oid,'EXECUTE'),
      has_function_privilege('authenticated',p.oid,'EXECUTE')
    into v_public_exec,v_anon_exec,v_auth_exec
    from pg_proc p where p.oid=v_oid;

    if v_public_exec or v_anon_exec then
      raise exception 'PUBLIC/anon EXECUTE must be revoked for public.%',v_sig;
    end if;
    if not v_auth_exec then
      raise exception 'authenticated EXECUTE grant missing for public.%',v_sig;
    end if;
    if not exists (
      select 1 from pg_proc p
      where p.oid=v_oid and p.prosecdef
        and p.proconfig @> array['search_path=""']::text[]
    ) then
      raise exception 'RPC must be SECURITY DEFINER with empty search_path: public.%',v_sig;
    end if;
  end loop;

  -- Private dashboard variants must never be callable by anon/authenticated.
  foreach v_sig in array array[
    'commercial_reseller_dashboard_unfiltered()',
    'commercial_reseller_financial_dashboard_unfiltered()'
  ] loop
    v_oid:=to_regprocedure('public.'||v_sig);
    if v_oid is not null and (
      has_function_privilege('anon',v_oid,'EXECUTE')
      or has_function_privilege('authenticated',v_oid,'EXECUTE')
      or exists(select 1 from aclexplode(coalesce((select proacl from pg_proc where oid=v_oid),
            acldefault('f',(select proowner from pg_proc where oid=v_oid)))) a
            where a.grantee=0 and a.privilege_type='EXECUTE')
    ) then
      raise exception 'unfiltered/internal RPC is exposed: public.%',v_sig;
    end if;
  end loop;
end
$$;

-- Required isolated-runtime negative/positive tests (not executable from this structural file):
-- A. Reseller A cannot fetch, report, approve, or mutate any tenant/invoice/report belonging to B.
-- B. Reseller cannot access a direct tenant or change business_tenants.reseller_id.
-- C. Suspended, terminated, not-yet-started, and expired resellers cannot create tenants,
--    issue customer collection reports, or submit remittances.
-- D. A suspended reseller may retain read-only access to its historical invoices/settlements
--    only if the product's retention policy explicitly allows it; no write operation is allowed.
-- E. Revoked/expired product grants cannot issue a new tenant license.
-- F. Concurrent tenant creation at quota-1 never results in quota+1; test two concurrent sessions.
-- G. Unauthorized owner operations fail even though authenticated EXECUTE is granted.
-- H. Duplicate collection/remittance requests are idempotently rejected; reports cannot exceed
--    outstanding invoice balance or Maaref due; review actions require platform owner identity.
-- I. A customer collection report is not a payment until owner verification; remittance is a
--    separate obligation and cannot be confused with reseller commission.
-- J. Historical invoice commission/collection snapshots remain unchanged after terms change.
-- K. Internal Maaref tenants (source_type='internal', where present) never enter reseller quotas
--    or reseller revenue/finance dashboards.
