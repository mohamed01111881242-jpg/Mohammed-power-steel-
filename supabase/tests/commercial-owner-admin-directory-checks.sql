-- Structural checks for the owner administration directory RPC.
-- Run on an isolated PostgreSQL database after the commercial migration chain.

do $$
declare v_oid regprocedure; v_def text;
begin
  v_oid:=to_regprocedure('public.commercial_owner_admin_directory()');
  if v_oid is null then raise exception 'owner directory RPC missing'; end if;
  if not exists(select 1 from pg_proc p where p.oid=v_oid and p.prosecdef
    and p.proconfig @> array['search_path=""']::text[]) then
    raise exception 'owner directory RPC must be SECURITY DEFINER with empty search_path';
  end if;
  if has_function_privilege('anon',v_oid,'EXECUTE') then
    raise exception 'anon execute must be revoked';
  end if;
  if not has_function_privilege('authenticated',v_oid,'EXECUTE') then
    raise exception 'authenticated execute grant missing';
  end if;
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
    where p.oid=v_oid and a.grantee=0 and a.privilege_type='EXECUTE') then
    raise exception 'PUBLIC execute must be revoked';
  end if;
  v_def:=pg_get_functiondef(v_oid);
  if position('private.is_platform_admin()' in v_def)=0 then
    raise exception 'owner-only permission guard missing';
  end if;
  if position('t.source_type=''direct'' and t.reseller_id is null' in v_def)=0 then
    raise exception 'direct tenant classification must require direct source and null reseller';
  end if;
  if position('t.source_type=''reseller'' and t.reseller_id is not null' in v_def)=0 then
    raise exception 'reseller tenant classification must require reseller source and reseller id';
  end if;
  if position('commercial.tenant_licenses' in v_def)=0 or position('commercial.products' in v_def)=0 then
    raise exception 'license/product detail missing from owner directory';
  end if;
  if position('active_licenses' in v_def)=0 then
    raise exception 'product active license counts missing';
  end if;
end;
$$;
