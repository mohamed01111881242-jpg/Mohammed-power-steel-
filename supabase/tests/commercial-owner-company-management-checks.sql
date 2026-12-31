-- Structural checks for owner company onboarding and lifecycle RPCs.
-- The legacy 3-argument signature is a compatibility wrapper; enforce the
-- owner guard and tenant-membership creation in the 4-argument implementation.
do $$
declare
  v_def text;
  v_inner_def text;
begin
  select pg_get_functiondef('public.commercial_owner_create_direct_tenant_for_email(text,text,text)'::regprocedure) into v_def;
  select pg_get_functiondef('public.commercial_owner_create_direct_tenant_for_email(text,text,text,text)'::regprocedure) into v_inner_def;
  if v_def not like '%commercial_owner_create_direct_tenant_for_email%'
     or v_def not like '%p_owner_email%'
     or v_inner_def not like '%private.is_platform_admin()%'
     or v_inner_def not like '%source_type%'
     or v_inner_def not like '%commercial.tenant_memberships%' then
    raise exception 'direct tenant creation wrapper must delegate to owner-only implementation that creates tenant membership';
  end if;
  if v_inner_def not like '%auth.users%' or v_inner_def not like '%membership_status%' then
    raise exception 'direct tenant creation must bind a registered account and activate its owner membership';
  end if;

  select pg_get_functiondef('public.commercial_owner_set_tenant_status(uuid,text)'::regprocedure) into v_def;
  if v_def not like '%private.is_platform_admin()%' or v_def not like '%closed%' or v_def not like '%for update%' then
    raise exception 'tenant status RPC must be owner-only, locked and protect closed records';
  end if;
  if has_function_privilege('anon','public.commercial_owner_create_direct_tenant_for_email(text,text,text)','EXECUTE')
     or has_function_privilege('anon','public.commercial_owner_create_direct_tenant_for_email(text,text,text,text)','EXECUTE') then
    raise exception 'anon must not execute direct tenant creation';
  end if;
  if has_function_privilege('anon','public.commercial_owner_set_tenant_status(uuid,text)','EXECUTE') then
    raise exception 'anon must not execute tenant status changes';
  end if;

  if not has_function_privilege('authenticated','public.commercial_owner_create_direct_tenant_for_email(text,text,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.commercial_owner_create_direct_tenant_for_email(text,text,text,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.commercial_owner_set_tenant_status(uuid,text)','EXECUTE') then
    raise exception 'authenticated owner RPC execute grants are missing';
  end if;
  if exists(
    select 1 from pg_proc p
    cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
    where p.oid in (
      'public.commercial_owner_create_direct_tenant_for_email(text,text,text)'::regprocedure,
      'public.commercial_owner_create_direct_tenant_for_email(text,text,text,text)'::regprocedure,
      'public.commercial_owner_set_tenant_status(uuid,text)'::regprocedure
    ) and a.grantee=0 and a.privilege_type='EXECUTE'
  ) then
    raise exception 'PUBLIC execute is forbidden for company management RPCs';
  end if;
  select pg_get_functiondef('public.commercial_owner_set_tenant_status(uuid,text)'::regprocedure) into v_def;
  if v_def not like '%suspended%'
     or v_def not like '%cancelled%'
     or v_def not like '%tenant_licenses%'
     or v_def not like '%closed company cannot be reactivated%' then
    raise exception 'tenant suspension and closure must update commercial license state and prevent reactivation';
  end if;
end $$;
