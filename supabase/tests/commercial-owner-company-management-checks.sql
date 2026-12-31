-- Structural checks for owner company onboarding and lifecycle RPCs.
do $$
declare
  v_name text;
  v_def text;
begin
  select pg_get_functiondef('public.commercial_owner_create_direct_tenant_for_email(text,text,text)'::regprocedure) into v_def;
  if v_def not like '%private.is_platform_admin()%' or v_def not like '%source_type%' or v_def not like '%commercial.tenant_memberships%' then
    raise exception 'direct tenant creation must be owner-only and create tenant membership';
  end if;
  select pg_get_functiondef('public.commercial_owner_set_tenant_status(uuid,text)'::regprocedure) into v_def;
  if v_def not like '%private.is_platform_admin()%' or v_def not like '%closed%' or v_def not like '%for update%' then
    raise exception 'tenant status RPC must be owner-only, locked and protect closed records';
  end if;
  if has_function_privilege('anon','public.commercial_owner_create_direct_tenant_for_email(text,text,text)','EXECUTE') then
    raise exception 'anon must not execute direct tenant creation';
  end if;
  if has_function_privilege('anon','public.commercial_owner_set_tenant_status(uuid,text)','EXECUTE') then
    raise exception 'anon must not execute tenant status changes';
  end if;

  if not has_function_privilege('authenticated','public.commercial_owner_create_direct_tenant_for_email(text,text,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.commercial_owner_set_tenant_status(uuid,text)','EXECUTE') then
    raise exception 'authenticated owner RPC execute grants are missing';
  end if;
  if exists(
    select 1 from pg_proc p
    cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
    where p.oid in (
      'public.commercial_owner_create_direct_tenant_for_email(text,text,text)'::regprocedure,
      'public.commercial_owner_set_tenant_status(uuid,text)'::regprocedure
    ) and a.grantee=0 and a.privilege_type='EXECUTE'
  ) then
    raise exception 'PUBLIC execute is forbidden for company management RPCs';
  end if;
  select pg_get_functiondef('public.commercial_owner_set_tenant_status(uuid,text)'::regprocedure) into v_def;
  if v_def not like '%set status = ''suspended''%'
     or v_def not like '%set status = ''cancelled''%'
     or v_def not like '%closed company cannot be reactivated%' then
    raise exception 'tenant suspension and closure must revoke commercial licenses safely';
  end if;
end $$;
