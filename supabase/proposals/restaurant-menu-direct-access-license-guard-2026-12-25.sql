-- PROPOSAL ONLY — do not apply to production until validated in an isolated replay and client reads are confirmed.
-- Public menu payloads must come through commercial_public_tenant_storefront(), which already checks
-- active license dates/status, product lifecycle, and a positive restaurants.max entitlement.
-- This closes the separate direct PostgREST table path that currently bypasses that license check.

begin;

create or replace function private.commercial_restaurant_org_has_active_menu_license(
  p_organization_id uuid
) returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from (
      select x.tenant_id
      from commercial.tenant_organization_links x
      where x.organization_id = p_organization_id
        and x.unit_type = 'restaurant'
        and x.status = 'active'

      union

      select b.tenant_id
      from commercial.tenant_branches b
      where b.branch_organization_id = p_organization_id
        and b.branch_status = 'active'
    ) tenant_scope
    join commercial.tenant_licenses l on l.tenant_id = tenant_scope.tenant_id
    join commercial.products p on p.id = l.product_id
    join commercial.license_entitlements le on le.license_id = l.id
    where p.code in ('maaref_core','digital_menu')
      and p.lifecycle_status in ('pilot','available')
      and l.status in ('trialing','active','grace')
      and (l.starts_at is null or l.starts_at <= now())
      and (l.ends_at is null or l.ends_at > now()
        or (l.status = 'grace' and l.grace_ends_at > now()))
      and (l.grace_ends_at is null or l.grace_ends_at > now())
      and le.entitlement_key = 'restaurants.max'
      and case
        when jsonb_typeof(le.entitlement_value) = 'number'
          then (le.entitlement_value #>> '{}')::integer
        else 0
      end > 0
  );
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
