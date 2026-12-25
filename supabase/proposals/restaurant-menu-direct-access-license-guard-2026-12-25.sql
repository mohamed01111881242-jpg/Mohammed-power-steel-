-- PROPOSAL ONLY — do not apply to production until validated in an isolated replay and client reads are confirmed.
-- Public menu payloads must come through commercial_public_tenant_storefront(), which already checks
-- active license dates/status, product lifecycle, and a positive restaurants.max entitlement.
-- This closes the separate direct PostgREST table path that currently bypasses that license check.

begin;

create or replace function private.commercial_restaurant_org_has_active_menu_license(
  p_organization_id uuid
) returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_tenant_bound boolean;
begin
  if p_organization_id is null then return false; end if;

  select exists(
    select 1 from commercial.tenant_organization_links x
    where x.organization_id=p_organization_id and x.unit_type='restaurant'
    union all
    select 1 from commercial.tenant_branches b
    where b.branch_organization_id=p_organization_id
    union all
    select 1 from commercial.business_tenants bt
    where bt.mapped_organization_id=p_organization_id
  ) into v_tenant_bound;

  -- Preserve standalone marketplace restaurant management, but never let a tenant-bound
  -- organization fall back to that path.
  if not v_tenant_bound then return true; end if;

  return exists(
    select 1
    from (
      select x.tenant_id from commercial.tenant_organization_links x
      where x.organization_id=p_organization_id and x.unit_type='restaurant' and x.status='active'
      union
      select bt.id from commercial.business_tenants bt
      where bt.mapped_organization_id=p_organization_id and bt.status='active'
      union
      select b.tenant_id
      from commercial.tenant_branches b
      join commercial.tenant_organization_links x
        on x.tenant_id=b.tenant_id
       and x.organization_id=b.brand_organization_id
       and x.unit_type='restaurant'
       and x.status='active'
      where b.branch_organization_id=p_organization_id and b.branch_status='active'
    ) mapping
    join commercial.business_tenants bt on bt.id=mapping.tenant_id
    join commercial.tenant_licenses l on l.tenant_id=bt.id
    join commercial.products pr on pr.id=l.product_id
    join commercial.license_entitlements le on le.license_id=l.id
    where bt.status='active'
      and pr.code in ('digital_menu','maaref_core')
      and pr.lifecycle_status in ('pilot','available')
      and l.status in ('active','trialing','grace')
      and (l.starts_at is null or l.starts_at<=now())
      and (
        (l.status in ('active','trialing') and (l.ends_at is null or l.ends_at>now()))
        or (l.status='grace' and l.grace_ends_at is not null and l.grace_ends_at>now())
      )
      and (l.grace_ends_at is null or l.grace_ends_at>now())
      and le.entitlement_key='restaurants.max'
      and jsonb_typeof(le.entitlement_value)='number'
      and (le.entitlement_value #>> '{}')::numeric>0
      and private.commercial_scope_access_allowed('tenant',bt.id,'tenant.digital_menu_pilot')
      and (
        (bt.source_type='direct' and bt.reseller_id is null and l.reseller_id is null)
        or
        (bt.source_type='reseller' and bt.reseller_id is not null and l.reseller_id=bt.reseller_id
          and exists(
            select 1 from commercial.resellers rs
            where rs.id=bt.reseller_id and rs.status='active'
              and (rs.contract_starts_at is null or rs.contract_starts_at<=now())
              and (rs.contract_ends_at is null or rs.contract_ends_at>=now())
          )
          and exists(
            select 1 from commercial.reseller_product_grants rpg
            where rpg.reseller_id=bt.reseller_id and rpg.product_id=pr.id
              and rpg.revoked_at is null and rpg.valid_from<=now()
              and (rpg.valid_until is null or rpg.valid_until>=now())
          ))
      )
  );
end;
$function$;

revoke all on function private.commercial_restaurant_org_has_active_menu_license(uuid)
  from public, anon;
grant execute on function private.commercial_restaurant_org_has_active_menu_license(uuid)
  to authenticated, service_role;

-- Anonymous storefront reads must use the license-gated SECURITY DEFINER RPC, not direct table access.
revoke select on public.restaurant_menu_items from anon;

drop policy if exists "Public can view listed restaurant menus"
  on public.restaurant_menu_items;

create policy "Licensed customers can view listed restaurant menus"
  on public.restaurant_menu_items
  for select
  to authenticated
  using (
    is_available = true
    and exists (
      select 1
      from public.organizations o
      where o.id = restaurant_menu_items.organization_id
        and o.account_type = 'restaurant'
        and o.is_listed = true
    )
    and private.commercial_restaurant_org_has_active_menu_license(
      restaurant_menu_items.organization_id
    )
  );

-- Menu management remains tenant-scoped and now also requires the active menu entitlement.
drop policy if exists "Restaurant managers manage menu"
  on public.restaurant_menu_items;

create policy "Licensed restaurant managers manage menu"
  on public.restaurant_menu_items
  for all
  to authenticated
  using (
    exists (
      select 1
      from public.organizations o
      join public.memberships m on m.organization_id = o.id
      where o.id = restaurant_menu_items.organization_id
        and o.account_type = 'restaurant'
        and m.user_id = (select auth.uid())
        and m.member_role in ('owner','admin','manager')
    )
    and private.commercial_restaurant_org_has_active_menu_license(
      restaurant_menu_items.organization_id
    )
  )
  with check (
    exists (
      select 1
      from public.organizations o
      join public.memberships m on m.organization_id = o.id
      where o.id = restaurant_menu_items.organization_id
        and o.account_type = 'restaurant'
        and m.user_id = (select auth.uid())
        and m.member_role in ('owner','admin','manager')
    )
    and private.commercial_restaurant_org_has_active_menu_license(
      restaurant_menu_items.organization_id
    )
  );

commit;
