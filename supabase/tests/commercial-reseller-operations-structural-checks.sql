-- Structural checks for reseller lifecycle and self-service onboarding RPCs.
-- Read-only assertions; execute only after migrations on an isolated test database.

do $$
declare
  v_name text;
  v_oid regprocedure;
begin
  foreach v_name in array array[
    'commercial_owner_set_reseller_status(uuid,text)',
    'commercial_owner_set_reseller_collection_mode(uuid,text)',
    'commercial_reseller_create_tenant_with_license(text,uuid,uuid,uuid,numeric,text,text,text,timestamptz,timestamptz,timestamptz)'
  ] loop
    v_oid := to_regprocedure('public.' || v_name);
    if v_oid is null then
      raise exception 'missing function: %', v_name;
    end if;
    if not exists (
      select 1 from pg_proc p
      where p.oid = v_oid
        and p.prosecdef
        and p.proconfig @> array['search_path=""']::text[]
    ) then
      raise exception 'function must be SECURITY DEFINER with empty search_path: %', v_name;
    end if;
    if has_function_privilege('anon', v_oid, 'EXECUTE') then
      raise exception 'anon must not execute function: %', v_name;
    end if;
    if not has_function_privilege('authenticated', v_oid, 'EXECUTE') then
      raise exception 'authenticated execute grant missing: %', v_name;
    end if;
  end loop;

  if exists (
    select 1
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'commercial'
      and c.relkind in ('r','p')
      and (
        has_table_privilege('anon', c.oid, 'SELECT')
        or has_table_privilege('anon', c.oid, 'INSERT')
        or has_table_privilege('anon', c.oid, 'UPDATE')
        or has_table_privilege('anon', c.oid, 'DELETE')
        or has_table_privilege('authenticated', c.oid, 'SELECT')
        or has_table_privilege('authenticated', c.oid, 'INSERT')
        or has_table_privilege('authenticated', c.oid, 'UPDATE')
        or has_table_privilege('authenticated', c.oid, 'DELETE')
      )
  ) then
    raise exception 'commercial base tables must remain inaccessible directly';
  end if;
end;
$$;

-- Runtime tests still required in isolated PostgreSQL:
-- 1. Non-reseller and suspended/expired reseller calls fail.
-- 2. Reseller A cannot act on reseller B or direct tenants.
-- 3. Missing/expired product grant fails.
-- 4. Concurrent onboarding cannot exceed max_business_tenants.
-- 5. max_business_tenants = 0 rejects all tenant onboarding.
-- 6. Unauthorized customer price and discount above ceiling fail.
-- 7. Retired/in-development product or inactive plan fails.
-- 8. Tenant, invited owner membership, license and entitlements roll back together on any error.
-- 9. Collection-mode change affects future licenses only; prior snapshots are unchanged.
-- 10. Terminated reseller cannot be reactivated.
