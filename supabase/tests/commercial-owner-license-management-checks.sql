-- Structural checks for owner license and tenant lifecycle controls.
do $$
declare v_def text;
begin
  select pg_get_functiondef('public.commercial_owner_update_license(uuid,text,timestamptz,timestamptz,timestamptz)'::regprocedure) into v_def;
  if v_def not like '%private.is_platform_admin()%' or v_def not like '%for update%'
     or v_def not like '%commercial.audit_log%' or v_def not like '%cancelled or expired licenses cannot be reactivated%'
     or v_def not like '%company must be active before activating its license%' then
    raise exception 'license management RPC is missing required owner, lock, audit or lifecycle guards';
  end if;
  if has_function_privilege('anon','public.commercial_owner_update_license(uuid,text,timestamptz,timestamptz,timestamptz)','EXECUTE') then
    raise exception 'anon must not execute license management';
  end if;
  if not has_function_privilege('authenticated','public.commercial_owner_update_license(uuid,text,timestamptz,timestamptz,timestamptz)','EXECUTE') then
    raise exception 'authenticated execute grant is required for owner-gated license RPC';
  end if;
  if exists(
    select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
    where p.oid='public.commercial_owner_update_license(uuid,text,timestamptz,timestamptz,timestamptz)'::regprocedure
      and a.grantee=0 and a.privilege_type='EXECUTE'
  ) then raise exception 'PUBLIC execute is forbidden for license management'; end if;

  select pg_get_functiondef('public.commercial_owner_set_tenant_status(uuid,text)'::regprocedure) into v_def;
  if v_def not like '%commercial.audit_log%' or v_def not like '%closed company cannot be reactivated%' then
    raise exception 'tenant lifecycle changes must be audited and protect closed companies';
  end if;
end $$;
