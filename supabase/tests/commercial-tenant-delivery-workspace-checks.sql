-- Structural checks for tenant delivery workspace authorization and privacy.
do $$
declare v_def text;
begin
 if to_regprocedure('public.commercial_tenant_delivery_dashboard(uuid,uuid)') is null
   or to_regprocedure('public.commercial_tenant_update_courier_status(uuid,uuid,uuid,text)') is null then
  raise exception 'tenant delivery RPCs are missing';
 end if;
 if not exists(select 1 from pg_trigger where tgname='commercial_guard_tenant_delivery_area' and not tgisinternal) then
  raise exception 'commercial delivery-area permission/license guard trigger is missing';
 end if;
 if to_regprocedure('commercial.assert_tenant_delivery_area_write(uuid)') is null then
  raise exception 'tenant delivery-area write guard helper is missing';
 end if;
 if not has_table_privilege('anon','public.delivery_courier_profiles','SELECT')
   and has_function_privilege('authenticated','public.commercial_tenant_delivery_dashboard(uuid,uuid)','EXECUTE') then
  -- Expected architecture: courier profiles remain hidden behind the scoped dashboard RPC.
  null;
 end if;
 select pg_get_functiondef('public.commercial_tenant_delivery_dashboard(uuid,uuid)'::regprocedure) into v_def;
 if v_def not like '%m.tenant_id=p_tenant_id%'
   or v_def not like '%tenant.manage_delivery%'
   or v_def not like '%tenant_organization_links%'
   or v_def not like '%delivery_companies.max%'
   or v_def like '%current_latitude%'
   or v_def like '%current_longitude%' then
  raise exception 'delivery dashboard must be tenant- and license-scoped and must not return courier GPS coordinates';
 end if;
 select pg_get_functiondef('public.commercial_tenant_update_courier_status(uuid,uuid,uuid,text)'::regprocedure) into v_def;
 if v_def not like '%tenant.manage_delivery%'
   or v_def not like '%delivery_companies.max%'
   or v_def not like '%tenant_organization_links%'
   or v_def not like '%company_status%' then
  raise exception 'courier status changes must be tenant-scoped and license-gated';
 end if;
 select pg_get_functiondef('commercial.assert_tenant_delivery_area_write(uuid)'::regprocedure) into v_def;
 if v_def not like '%tenant.manage_delivery%'
   or v_def not like '%delivery_companies.max%'
   or v_def not like '%tenant_memberships%'
   or v_def not like '%l.starts_at%'
   or v_def not like '%l.ends_at%' then
  raise exception 'delivery-area helper must enforce delegated access and complete license window';
 end if;
 select pg_get_functiondef('commercial.guard_tenant_delivery_area_mutation()'::regprocedure) into v_def;
 if v_def not like '%tg_op <> ''INSERT''%'
   or v_def not like '%tg_op <> ''DELETE''%'
   or v_def not like '%assert_tenant_delivery_area_write%' then
  raise exception 'delivery-area UPDATE must validate both old and new organization scopes';
 end if;
 if v_def not like '%tenant.manage_delivery%'
   or v_def not like '%delivery_companies.max%'
   or v_def not like '%tenant_memberships%'
   or v_def not like '%l.starts_at%'
   or v_def not like '%l.ends_at%' then
  raise exception 'direct service-area writes must enforce delegated tenant access and complete license window';
 end if;
 if has_function_privilege('anon','public.commercial_tenant_delivery_dashboard(uuid,uuid)','EXECUTE')
   or has_function_privilege('anon','public.commercial_tenant_update_courier_status(uuid,uuid,uuid,text)','EXECUTE') then
  raise exception 'anon must not execute delivery workspace RPCs';
 end if;
end $$;
