-- Read-only structural checks for the commercial authorization foundation.
-- Run only after the feature migrations are installed in an isolated test database.
-- These checks inspect catalog metadata; they do not simulate JWT/RLS identities.

do $$
declare
  v_rls boolean;
  v_grants bigint;
  v_owner_index bigint;
  v_audit_trigger bigint;
begin
  select c.relrowsecurity into v_rls
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='commercial' and c.relname='tenant_memberships';
  if v_rls is distinct from true then
    raise exception 'tenant_memberships must have RLS enabled';
  end if;

  select count(*) into v_grants
  from information_schema.role_table_grants
  where table_schema='commercial'
    and table_name='tenant_memberships'
    and grantee in ('anon','authenticated');
  if v_grants <> 0 then
    raise exception 'tenant_memberships must not have direct API grants';
  end if;

  select count(*) into v_owner_index
  from pg_indexes
  where schemaname='commercial'
    and tablename='tenant_memberships'
    and indexname='commercial_tenant_memberships_one_active_owner_idx';
  if v_owner_index <> 1 then
    raise exception 'one-active-owner partial unique index is missing';
  end if;

  select count(*) into v_audit_trigger
  from pg_trigger t
  join pg_class c on c.oid=t.tgrelid
  join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='commercial'
    and c.relname='tenant_memberships'
    and t.tgname='commercial_tenant_memberships_audit'
    and not t.tgisinternal;
  if v_audit_trigger <> 1 then
    raise exception 'tenant membership audit trigger is missing';
  end if;
end $$;

-- Required identity/RLS negative tests (execute in a JWT-aware isolated environment):
-- 1. unauthenticated user cannot select/insert/update/delete any commercial row.
-- 2. reseller A cannot read reseller B or B's tenants/grants/licenses.
-- 3. reseller cannot create a tenant for another reseller or a direct tenant.
-- 4. reseller cannot exceed product grant tenant count, discount, price or validity.
-- 5. invited/suspended/revoked tenant membership grants no tenant access.
-- 6. tenant member cannot manage memberships, licenses, plan or billing.
-- 7. tenant A cannot read or mutate tenant B, even when IDs are supplied directly.
-- 8. non-platform-owner cannot mutate products, plans, grants, collection mode or audit.
-- 9. attempted second active tenant owner fails; ownership transfer is atomic.
-- 10. update/delete of commercial.audit_log fails.
