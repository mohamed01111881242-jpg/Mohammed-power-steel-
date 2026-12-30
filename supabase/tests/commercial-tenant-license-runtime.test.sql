-- Disposable database checks for the commercial owner tenant/licensing boundary.
\set ON_ERROR_STOP on

do $$
declare
  v_rls boolean;
  v_source text;
begin
  if has_function_privilege('anon','public.commercial_owner_admin_directory()','EXECUTE')
     or has_function_privilege('anon','public.commercial_owner_create_direct_tenant_for_email(text,text,text)','EXECUTE')
     or has_function_privilege('anon','public.commercial_owner_set_tenant_status(uuid,text)','EXECUTE')
     or has_function_privilege('anon','public.commercial_owner_issue_license(uuid,uuid,uuid,numeric,text,timestamptz,timestamptz,timestamptz)','EXECUTE')
     or has_function_privilege('anon','public.commercial_owner_update_license(uuid,text,timestamptz,timestamptz,timestamptz)','EXECUTE') then
    raise exception 'Anonymous callers must not execute commercial owner administration RPCs';
  end if;

  if not has_function_privilege('authenticated','public.commercial_owner_admin_directory()','EXECUTE')
     or not has_function_privilege('authenticated','public.commercial_owner_create_direct_tenant_for_email(text,text,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.commercial_owner_set_tenant_status(uuid,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.commercial_owner_issue_license(uuid,uuid,uuid,numeric,text,timestamptz,timestamptz,timestamptz)','EXECUTE')
     or not has_function_privilege('authenticated','public.commercial_owner_update_license(uuid,text,timestamptz,timestamptz,timestamptz)','EXECUTE') then
    raise exception 'Commercial owner RPC grants are incomplete for authenticated callers';
  end if;

  select c.relrowsecurity into v_rls
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='commercial' and c.relname='business_tenants';
  if v_rls is distinct from true then
    raise exception 'Commercial business tenants must have RLS enabled';
  end if;

  select c.relrowsecurity into v_rls
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='commercial' and c.relname='tenant_licenses';
  if v_rls is distinct from true then
    raise exception 'Commercial tenant licenses must have RLS enabled';
  end if;

  if not exists(select 1 from pg_trigger t join pg_class c on c.oid=t.tgrelid
    join pg_namespace n on n.oid=c.relnamespace
    where not t.tgisinternal and n.nspname='commercial' and c.relname='business_tenants'
      and t.tgname='commercial_tenants_audit')
     or not exists(select 1 from pg_trigger t join pg_class c on c.oid=t.tgrelid
    join pg_namespace n on n.oid=c.relnamespace
    where not t.tgisinternal and n.nspname='commercial' and c.relname='tenant_licenses'
      and t.tgname='commercial_tenant_licenses_audit') then
    raise exception 'Commercial company and license audit triggers are missing';
  end if;

  select p.prosrc into v_source
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname='commercial_owner_issue_license';
  if v_source is null or position('v_tenant_status is distinct from ''active''' in v_source)=0
     or position('p_status in (''trialing'',''active'')' in v_source)=0 then
    raise exception 'Live license issuance must require an active company';
  end if;
end;
$$;

select 'commercial tenant and license runtime assertions passed' as result;
