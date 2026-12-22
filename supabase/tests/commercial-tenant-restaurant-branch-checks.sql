-- Structural checks for tenant branch isolation and existing restaurant routing compatibility.
do $$
declare v_def text;
begin
 if to_regclass('commercial.tenant_branches') is null
  or to_regprocedure('public.commercial_tenant_create_branch(uuid,uuid,text,text,text)') is null
  or to_regprocedure('public.commercial_tenant_branch_dashboard(uuid,uuid)') is null then
  raise exception 'tenant branch foundation is missing';
 end if;
 if not (select relrowsecurity from pg_class where oid='commercial.tenant_branches'::regclass) then
  raise exception 'tenant branches must have RLS enabled';
 end if;
 select pg_get_functiondef('public.commercial_tenant_create_branch(uuid,uuid,text,text,text)'::regprocedure) into v_def;
 if v_def not like '%tenant.manage_restaurants%'
  or v_def not like '%tenant.manage_branches%'
  or v_def not like '%branches.max%'
  or v_def not like '%tenant_organization_links%'
  or v_def not like '%restaurant_menu_items%'
  or v_def not like '%restaurant_operating_hours%'
  or v_def like '%restaurant_pickup_locations%' then
  raise exception 'branch creation must be tenant-scoped, licensed, copy menu/hours, and not copy pickup GPS';
 end if;
 select pg_get_functiondef('public.commercial_tenant_branch_dashboard(uuid,uuid)'::regprocedure) into v_def;
 if v_def not like '%tenant.manage_restaurants%'
  or v_def not like '%tenant.manage_branches%'
  or v_def not like '%branches.max%'
  or v_def not like '%tenant_branches%' then
  raise exception 'branch dashboard must enforce tenant permissions and branch quotas';
 end if;
 if has_function_privilege('anon','public.commercial_tenant_create_branch(uuid,uuid,text,text,text)','EXECUTE')
  or has_function_privilege('anon','public.commercial_tenant_branch_dashboard(uuid,uuid)','EXECUTE') then
  raise exception 'anon must not execute tenant branch management RPCs';
 end if;
end $$;
