do $$
declare v_def text;
begin
  select pg_get_functiondef('public.commercial_owner_update_reseller_contract(uuid,text,timestamptz,timestamptz)'::regprocedure) into v_def;
  if v_def not like '%private.is_platform_admin()%' or v_def not like '%for update%' or v_def not like '%commercial.audit_log%' then
    raise exception 'reseller contract update must be owner-only, locked and audited';
  end if;
  select pg_get_functiondef('public.commercial_owner_replace_reseller_product_grant(uuid,integer,numeric,boolean,timestamptz,timestamptz)'::regprocedure) into v_def;
  if v_def not like '%private.is_platform_admin()%' or v_def not like '%for update%'
     or v_def not like '%revoked_at%' or v_def not like '%commercial.audit_log%' then
    raise exception 'grant replacement must lock, revoke old grant and audit new grant';
  end if;
  if has_function_privilege('anon','public.commercial_owner_update_reseller_contract(uuid,text,timestamptz,timestamptz)','EXECUTE')
     or has_function_privilege('anon','public.commercial_owner_replace_reseller_product_grant(uuid,integer,numeric,boolean,timestamptz,timestamptz)','EXECUTE') then
    raise exception 'anon cannot execute owner reseller controls';
  end if;
  if not has_function_privilege('authenticated','public.commercial_owner_update_reseller_contract(uuid,text,timestamptz,timestamptz)','EXECUTE')
     or not has_function_privilege('authenticated','public.commercial_owner_replace_reseller_product_grant(uuid,integer,numeric,boolean,timestamptz,timestamptz)','EXECUTE') then
    raise exception 'authenticated owner RPC grants are missing';
  end if;
  if exists(
    select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
    where p.oid in (
      'public.commercial_owner_update_reseller_contract(uuid,text,timestamptz,timestamptz)'::regprocedure,
      'public.commercial_owner_replace_reseller_product_grant(uuid,integer,numeric,boolean,timestamptz,timestamptz)'::regprocedure
    ) and a.grantee=0 and a.privilege_type='EXECUTE'
  ) then raise exception 'PUBLIC execute forbidden for owner reseller controls'; end if;
end $$;
