-- Structural checks for owner-controlled plan entitlements.
do $$
declare v_set text; v_list text;
begin
 select pg_get_functiondef('public.commercial_owner_set_plan_entitlement(uuid,text,jsonb)'::regprocedure) into v_set;
 select pg_get_functiondef('public.commercial_owner_plan_entitlements(uuid)'::regprocedure) into v_list;
 if v_set not like '%private.is_platform_admin()%'
    or v_set not like '%commercial.plan_entitlements%'
    or v_set not like '%commercial.audit_log%'
    or v_set not like '%restaurants.max%'
    or v_set not like '%delivery_companies.max%' then
   raise exception 'plan entitlement writes must be owner-only, audited and validate operating-unit limits';
 end if;
 if v_list not like '%private.is_platform_admin()%'
    or v_list not like '%p_plan_id%' then
   raise exception 'plan entitlement reads must be owner-only and plan-scoped';
 end if;
 if has_function_privilege('anon','public.commercial_owner_set_plan_entitlement(uuid,text,jsonb)','EXECUTE')
    or has_function_privilege('anon','public.commercial_owner_plan_entitlements(uuid)','EXECUTE') then
   raise exception 'anon must not execute owner entitlement RPCs';
 end if;
 if not has_function_privilege('authenticated','public.commercial_owner_set_plan_entitlement(uuid,text,jsonb)','EXECUTE')
    or not has_function_privilege('authenticated','public.commercial_owner_plan_entitlements(uuid)','EXECUTE') then
   raise exception 'authenticated owner entitlement RPC grants are missing';
 end if;
end $$;
