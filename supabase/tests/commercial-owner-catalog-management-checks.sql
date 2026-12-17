-- Structural checks for owner-managed catalog controls. Run only on isolated PostgreSQL.
do $$
declare v_name text; v_oid regprocedure; v_def text;
begin
  foreach v_name in array array[
    'commercial_owner_create_product(text,text,text,text,text,text)',
    'commercial_owner_update_product(uuid,text,text,text,text,text)',
    'commercial_owner_update_product_plan(uuid,text,text,numeric,text,boolean)',
    'commercial_owner_dashboard()'
  ] loop
    v_oid:=to_regprocedure('public.'||v_name);
    if v_oid is null then raise exception 'missing owner catalog RPC: %',v_name; end if;
    if not exists(select 1 from pg_proc p where p.oid=v_oid and p.prosecdef
      and p.proconfig @> array['search_path=""']::text[]) then
      raise exception 'RPC must be SECURITY DEFINER with empty search_path: %',v_name;
    end if;
    if has_function_privilege('anon',v_oid,'EXECUTE') then raise exception 'anon execute forbidden: %',v_name; end if;
    if not has_function_privilege('authenticated',v_oid,'EXECUTE') then raise exception 'authenticated grant missing: %',v_name; end if;
    if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
      where p.oid=v_oid and a.grantee=0 and a.privilege_type='EXECUTE') then
      raise exception 'PUBLIC execute forbidden: %',v_name;
    end if;
  end loop;
  v_oid:=to_regprocedure('public.commercial_owner_update_product(uuid,text,text,text,text,text)');
  v_def:=pg_get_functiondef(v_oid);
  if position('private.is_platform_admin()' in v_def)=0 or position('commercial.audit_log' in v_def)=0 then
    raise exception 'product update must be owner-only and audited';
  end if;
  v_oid:=to_regprocedure('public.commercial_owner_update_product_plan(uuid,text,text,numeric,text,boolean)');
  v_def:=pg_get_functiondef(v_oid);
  if position('private.is_platform_admin()' in v_def)=0 or position('commercial.audit_log' in v_def)=0 then
    raise exception 'plan update must be owner-only and audited';
  end if;
  v_oid:=to_regprocedure('public.commercial_owner_dashboard()');
  v_def:=pg_get_functiondef(v_oid);
  if position('''description''' in v_def)=0 or position('''product_kind''' in v_def)=0
     or position('''version''' in v_def)=0 or position('''is_active''' in v_def)=0 then
    raise exception 'owner dashboard must expose editable product and active/inactive plan fields';
  end if;
end;
$$;
