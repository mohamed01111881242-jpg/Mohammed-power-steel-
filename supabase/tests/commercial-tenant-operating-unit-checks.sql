-- Structural checks for tenant operating-unit creation and entitlement boundaries.
do $$
declare v_def text; v_owner text;
begin
 if to_regclass('commercial.tenant_organization_links') is null then
   raise exception 'tenant operating-unit link table is missing';
 end if;
 if not (select relrowsecurity from pg_class where oid='commercial.tenant_organization_links'::regclass) then
   raise exception 'tenant operating-unit links must have RLS enabled';
 end if;
 if has_table_privilege('anon','commercial.tenant_organization_links','SELECT')
    or has_table_privilege('authenticated','commercial.tenant_organization_links','INSERT') then
   raise exception 'operating-unit links must not be directly accessible through API roles';
 end if;
 select pg_get_functiondef('public.commercial_tenant_create_operating_unit(uuid,text,text,text,text,text,text)'::regprocedure) into v_def;
 if v_def not like '%m.tenant_id=p_tenant_id%'
    or v_def not like '%m.user_id=auth.uid()%'
    or v_def not like '%tenant.manage_restaurants%'
    or v_def not like '%tenant.manage_delivery%'
    or v_def not like '%restaurants.max%'
    or v_def not like '%lifecycle_status in (''pilot'',''available'')%'
    or v_def not like '%delivery_companies.max%'
    or v_def not like '%for update%'
    or v_def not like '%public.organizations%'
    or v_def not like '%public.memberships%'
    or v_def not like '%is_listed%'
    or v_def not like '%commercial.audit_log%' then
   raise exception 'operating-unit creation must enforce tenant membership, owner policies, licensed quotas, serialized writes and audit';
 end if;
 select pg_get_functiondef('public.commercial_owner_set_access_policy(text,uuid,text,boolean)'::regprocedure) into v_owner;
 if v_owner not like '%tenant.manage_restaurants%' or v_owner not like '%tenant.manage_delivery%' then
   raise exception 'owner permission editor must accept the two operating-unit capability keys';
 end if;
 if has_function_privilege('anon','public.commercial_tenant_create_operating_unit(uuid,text,text,text,text,text,text)','EXECUTE')
    or not has_function_privilege('authenticated','public.commercial_tenant_create_operating_unit(uuid,text,text,text,text,text,text)','EXECUTE') then
   raise exception 'operating-unit RPC grants are incorrect';
 end if;

 select pg_get_functiondef('public.commercial_tenant_dashboard(uuid)'::regprocedure) into v_def;
 if v_def not like '%operating_units%'
    or v_def not like '%restaurants.max%'
    or v_def not like '%delivery_companies.max%'
    or v_def not like '%tenant.manage_restaurants%'
    or v_def not like '%tenant.manage_delivery%' then
   raise exception 'company dashboard must return tenant-scoped units and permission/license quota state';
 end if;
 if v_def not like '%commercial.tenant_organization_links%'
    or v_def not like '%public.organizations%' then
   raise exception 'company dashboard must join only the tenant linked operating organizations';
 end if;
end $$;
