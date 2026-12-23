-- Structural checks for reseller lifecycle and self-service onboarding RPCs.
-- Read-only assertions; execute only after migrations on an isolated test database.

do $$
declare
  v_name text;
  v_oid regprocedure;
  v_def text;
begin
  foreach v_name in array array[
    'commercial_owner_set_reseller_status(uuid,text)',
    'commercial_owner_set_reseller_collection_mode(uuid,text)',
    'commercial_reseller_create_tenant_with_license(text,uuid,uuid,uuid,numeric,text,text,text,timestamptz,timestamptz,timestamptz)',
    'commercial_tenant_accept_owner_invitation(uuid)'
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

  v_oid := to_regprocedure('public.commercial_reseller_create_tenant_with_license(text,uuid,uuid,uuid,numeric,text,text,text,timestamptz,timestamptz,timestamptz)');
  v_def := pg_get_functiondef(v_oid);
  if position('pg_advisory_xact_lock' in v_def) = 0
     or position('v_used_tenants >= v_max_tenants' in v_def) = 0
     or position('v_discount > v_max_discount' in v_def) = 0
     or position('may_set_customer_price' in v_def) = 0
     or position('auth.uid()' in v_def) = 0
     or position('membership_status' in v_def) = 0 then
    raise exception 'reseller onboarding function is missing a required server-side guard';
  end if;

  if not exists (
    select 1 from pg_indexes
    where schemaname = 'commercial'
      and indexname = 'commercial_resellers_one_active_owner_idx'
  ) then
    raise exception 'one-active-reseller-owner uniqueness index missing';
  end if;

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
-- 11. Only the invited owner can accept the invitation; repeated acceptance fails.
-- 12. Accepting an invitation does not activate a tenant whose license is not trialing/active.
