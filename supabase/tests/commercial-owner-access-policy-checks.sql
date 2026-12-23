-- Structural checks for owner-controlled reseller and direct-company permissions.
do $$
declare v_def text;
begin
 if coalesce((select column_default from information_schema.columns where table_schema='commercial' and table_name='owner_access_policies' and column_name='is_allowed'),'') not like '%false%' then
   raise exception 'owner access policy must default to deny';
 end if;
 select pg_get_functiondef('private.commercial_scope_access_allowed(text,uuid,text)'::regprocedure) into v_def;
 if v_def not like '%coalesce%' or v_def not like '%false%' then
   raise exception 'missing owner policy must resolve to deny';
 end if;
 if not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='commercial' and c.relname='owner_access_policies' and c.relrowsecurity) then
   raise exception 'owner access policy table must have RLS enabled';
 end if;
 if has_table_privilege('anon','commercial.owner_access_policies','SELECT')
    or has_table_privilege('authenticated','commercial.owner_access_policies','SELECT') then
   raise exception 'commercial access policies must not be directly readable';
 end if;
 select pg_get_functiondef('public.commercial_owner_set_access_policy(text,uuid,text,boolean)'::regprocedure) into v_def;
 if v_def not like '%private.is_platform_admin()%' or v_def not like '%owner_access_policies%'
    or v_def not like '%commercial.audit_log%' or v_def not like '%capability is not in the approved permission catalog%' then
   raise exception 'policy changes must be owner-only, allowlisted and audited';
 end if;
 select pg_get_functiondef('commercial.enforce_reseller_company_creation_policy()'::regprocedure) into v_def;
 if v_def not like '%commercial_scope_access_allowed%' or v_def not like '%reseller.create_companies%' then
   raise exception 'reseller company creation must enforce owner authorization server-side';
 end if;
 select pg_get_functiondef('public.commercial_reseller_dashboard()'::regprocedure) into v_def;
 if v_def not like '%commercial_scope_access_allowed%' or v_def not like '%commercial_reseller_dashboard_unfiltered%' then
   raise exception 'reseller dashboard must filter companies and grants by owner policies';
 end if;
 select pg_get_functiondef('public.commercial_reseller_financial_dashboard()'::regprocedure) into v_def;
 if v_def not like '%commercial_scope_access_allowed%' or v_def not like '%commercial_reseller_financial_dashboard_unfiltered%' then
   raise exception 'reseller finance dashboard must filter financial data by owner policy';
 end if;
 select pg_get_functiondef('commercial.enforce_reseller_finance_submission_policy()'::regprocedure) into v_def;
 if v_def not like '%reseller.report_collections%' then raise exception 'reseller collection and remittance submissions must be permission checked'; end if;
 select pg_get_functiondef('commercial.enforce_reseller_custom_pricing_policy()'::regprocedure) into v_def;
 if v_def not like '%reseller.manage_customer_pricing%' then raise exception 'reseller discount pricing must be permission checked'; end if;
 select pg_get_functiondef('public.commercial_reseller_access()'::regprocedure) into v_def;
 if v_def not like '%commercial_scope_access_allowed%' or v_def not like '%reseller.create_companies%' then
   raise exception 'reseller access RPC must expose only effective owner-controlled policy';
 end if;
 if has_function_privilege('anon','public.commercial_reseller_dashboard()','EXECUTE')
    or has_function_privilege('anon','public.commercial_reseller_financial_dashboard()','EXECUTE')
    or has_function_privilege('authenticated','public.commercial_reseller_dashboard_unfiltered()','EXECUTE')
    or has_function_privilege('authenticated','public.commercial_reseller_financial_dashboard_unfiltered()','EXECUTE') then
   raise exception 'unfiltered reseller dashboards must not be exposed to API roles';
 end if;
 if has_function_privilege('anon','public.commercial_reseller_access()','EXECUTE') then
   raise exception 'anon cannot execute reseller access RPC';
 end if;
 if not has_function_privilege('authenticated','public.commercial_reseller_access()','EXECUTE') then
   raise exception 'authenticated reseller access RPC grant missing';
 end if;
 if has_function_privilege('anon','public.commercial_owner_access_targets()','EXECUTE')
    or has_function_privilege('anon','public.commercial_owner_set_access_policy(text,uuid,text,boolean)','EXECUTE') then
   raise exception 'anon cannot execute owner access policy RPCs';
 end if;
 if not has_function_privilege('authenticated','public.commercial_owner_access_targets()','EXECUTE')
    or not has_function_privilege('authenticated','public.commercial_owner_set_access_policy(text,uuid,text,boolean)','EXECUTE') then
   raise exception 'authenticated RPC grants missing';
 end if;
end $$;
