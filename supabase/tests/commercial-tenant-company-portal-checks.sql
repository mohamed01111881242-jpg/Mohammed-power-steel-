-- Structural checks for direct-company portal, branding and domain safeguards.
do $$
declare v_def text;
begin
 if to_regclass('commercial.tenant_branding') is null then
   raise exception 'tenant branding table is missing';
 end if;
 if not (select relrowsecurity from pg_class where oid='commercial.tenant_branding'::regclass) then
   raise exception 'tenant branding must have RLS enabled';
 end if;
 if has_table_privilege('anon','commercial.tenant_branding','SELECT')
    or has_table_privilege('authenticated','commercial.tenant_branding','SELECT')
    or has_table_privilege('authenticated','commercial.tenant_branding','UPDATE') then
   raise exception 'tenant branding must not be directly accessible through API roles';
 end if;

 select pg_get_functiondef('public.commercial_tenant_dashboard(uuid)'::regprocedure) into v_def;
 if v_def not like '%m.tenant_id=p_tenant_id%'
    or v_def not like '%m.user_id=auth.uid()%'
    or v_def not like '%membership_status=''active''%'
    or v_def not like '%tenant.view_dashboard%'
    or v_def not like '%commercial.license_entitlements%' then
   raise exception 'company dashboard must be tenant-scoped, membership-scoped, owner-delegated and license-aware';
 end if;

 select pg_get_functiondef('public.commercial_tenant_update_branding(uuid,text,text,text,text,text,text)'::regprocedure) into v_def;
 if v_def not like '%m.tenant_id=p_tenant_id%'
    or v_def not like '%m.user_id=auth.uid()%'
    or v_def not like '%v_role<>''owner''%'
    or v_def not like '%tenant.manage_profile%'
    or v_def not like '%pending_verification%'
    or v_def not like '%public_enabled=false%'
    or v_def not like '%commercial.audit_log%' then
   raise exception 'branding update must be owner-only, delegated, audited and keep public publishing disabled';
 end if;

 if has_function_privilege('anon','public.commercial_tenant_dashboard(uuid)','EXECUTE')
    or has_function_privilege('anon','public.commercial_tenant_update_branding(uuid,text,text,text,text,text,text)','EXECUTE') then
   raise exception 'anon must not execute company portal RPCs';
 end if;
 if not has_function_privilege('authenticated','public.commercial_tenant_dashboard(uuid)','EXECUTE')
    or not has_function_privilege('authenticated','public.commercial_tenant_update_branding(uuid,text,text,text,text,text,text)','EXECUTE') then
   raise exception 'authenticated company portal RPC grants are missing';
 end if;
end $$;
