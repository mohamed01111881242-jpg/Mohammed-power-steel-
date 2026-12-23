-- Read-only structural checks for owner-only commercial RPCs.
-- Run only in an isolated database after applying the feature migrations.
-- Does not replace authenticated/unauthenticated runtime identity tests.

do $$
declare
  v_name text;
  v_oid oid;
  v_definer boolean;
  v_search_path text[];
begin
  foreach v_name in array array[
    'commercial_owner_create_reseller',
    'commercial_owner_grant_reseller_product',
    'commercial_owner_create_tenant',
    'commercial_owner_issue_license'
  ] loop
    select p.oid, p.prosecdef, p.proconfig
      into v_oid, v_definer, v_search_path
    from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname=v_name;

    if v_oid is null then
      raise exception 'missing owner RPC: %', v_name;
    end if;
    if v_definer is distinct from true then
      raise exception 'owner RPC must be SECURITY DEFINER: %', v_name;
    end if;
    if not ('search_path=""' = any(coalesce(v_search_path, array[]::text[]))) then
      raise exception 'owner RPC must pin an empty search_path: %', v_name;
    end if;
    if has_function_privilege('anon', v_oid, 'EXECUTE') then
      raise exception 'anon must not execute owner RPC: %', v_name;
    end if;
    if not has_function_privilege('authenticated', v_oid, 'EXECUTE') then
      raise exception 'authenticated role must be able to invoke guarded RPC: %', v_name;
    end if;
    if exists (
      select 1
      from aclexplode(coalesce(
        (select p2.proacl from pg_proc p2 where p2.oid=v_oid),
        acldefault('f', (select p2.proowner from pg_proc p2 where p2.oid=v_oid))
      )) a
      where a.grantee=0 and a.privilege_type='EXECUTE'
    ) then
      raise exception 'PUBLIC must not execute owner RPC: %', v_name;
    end if;
  end loop;
end $$;

-- Table access must remain closed even though the RPCs are callable.
do $$
declare
  v_count bigint;
begin
  select count(*) into v_count
  from information_schema.role_table_grants
  where table_schema='commercial'
    and grantee in ('anon','authenticated');
  if v_count <> 0 then
    raise exception 'commercial tables must not have direct API grants';
  end if;
end $$;

-- Required runtime negative tests in an isolated JWT-aware environment:
-- 1. authenticated non-owner cannot create reseller, grant product, create tenant or issue license.
-- 2. anon cannot invoke any owner RPC.
-- 3. owner cannot grant a retired/missing product or invalid discount/tenant limits.
-- 4. tenant creation rejects direct+reseller_id and reseller-without-reseller_id combinations.
-- 5. tenant creation rejects inactive/out-of-contract reseller.
-- 6. license issuance rejects non-pilot/non-available products and inactive/mismatched plans.
-- 7. reseller license issuance rejects missing/expired product grants.
-- 8. reseller collection_mode is snapshotted; later reseller changes do not rewrite existing license snapshots.
-- 9. plan entitlements are copied to the issued license without caller-supplied entitlement escalation.
