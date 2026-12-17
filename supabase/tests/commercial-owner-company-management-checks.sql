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
end $$;
