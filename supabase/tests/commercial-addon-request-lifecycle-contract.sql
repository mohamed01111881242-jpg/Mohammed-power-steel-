-- Structural release gates for the add-on request lifecycle; run only in disposable PostgreSQL.
do $$
declare
  v_oid oid;
  v_def text;
begin
  if not exists (
    select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='commercial' and c.relname='addon_requests' and c.relrowsecurity
  ) then raise exception 'addon_requests must exist with RLS enabled'; end if;

  if has_table_privilege('anon','commercial.addon_requests','select')
     or has_table_privilege('authenticated','commercial.addon_requests','select')
     or has_table_privilege('authenticated','commercial.addon_requests','insert')
     or has_table_privilege('authenticated','commercial.addon_requests','update') then
    raise exception 'direct API table access must remain denied'; end if;


  select p.oid,pg_get_functiondef(p.oid) into v_oid,v_def
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname='commercial_tenant_list_addon_catalog';
  if v_oid is null or not (select prosecdef from pg_proc where oid=v_oid)
     or has_function_privilege('anon',v_oid,'execute')
     or not has_function_privilege('authenticated',v_oid,'execute')
     or position('tm.tenant_id=p_tenant_id' in v_def)=0 then
    raise exception 'tenant add-on catalog must be tenant-scoped and authenticated-only'; end if;

  select p.oid, pg_get_functiondef(p.oid) into v_oid,v_def
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname='commercial_tenant_submit_addon_request'
    and pg_get_function_identity_arguments(p.oid) like 'p_tenant_id uuid, p_product_id uuid%';
  if v_oid is null or not (select prosecdef from pg_proc where oid=v_oid) then
    raise exception 'tenant submit RPC must be SECURITY DEFINER'; end if;
  if position('tm.tenant_id=p_tenant_id' in v_def)=0
     or position('tm.member_role in (''owner'',''admin'')' in v_def)=0
     or position('tm.membership_status=''active''' in v_def)=0
     or position('bt.status=''active''' in v_def)=0 then
    raise exception 'tenant submit must enforce explicit active owner/admin tenant scope'; end if;
  if has_function_privilege('anon',v_oid,'execute')
     or not has_function_privilege('authenticated',v_oid,'execute')
     or position('on conflict (tenant_id,requested_by,idempotency_key) do nothing' in lower(v_def))=0 then
    raise exception 'tenant submit execute grants are incorrect'; end if;

  select p.oid,pg_get_functiondef(p.oid) into v_oid,v_def
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname='commercial_owner_review_addon_request';
  if v_oid is null or not (select prosecdef from pg_proc where oid=v_oid)
     or has_function_privilege('anon',v_oid,'execute')
     or not has_function_privilege('authenticated',v_oid,'execute')
     or position('private.is_platform_admin()' in v_def)=0
     or position('for update' in lower(v_def))=0 then
    raise exception 'owner review RPC must be owner-only and row-locked'; end if;

  select p.oid,pg_get_functiondef(p.oid) into v_oid,v_def
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname='commercial_owner_activate_addon_request';
  if v_oid is null or not (select prosecdef from pg_proc where oid=v_oid)
     or has_function_privilege('anon',v_oid,'execute')
     or position('private.is_platform_admin()' in v_def)=0
     or position('commercial_owner_issue_license' in v_def)=0
     or position('for update' in lower(v_def))=0 then
    raise exception 'activation must be owner-only, row-locked and use canonical license issuance'; end if;

  if not exists (
    select 1 from pg_indexes
    where schemaname='commercial' and indexname='commercial_addon_requests_one_open_product_idx'
  ) then raise exception 'one-open-request uniqueness guard is missing'; end if;
end $$;

select 'PASS: add-on request lifecycle structural security contract' as result;
