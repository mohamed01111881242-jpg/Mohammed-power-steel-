-- Dedicated, tenant-scoped permission for the limited digital-menu pilot.
-- Proposal only: do not apply to production until the complete pilot package is reviewed.
-- This deliberately does not grant tenant.manage_restaurants, tenant.manage_catalog,
-- tenant.manage_orders, branch creation, or additional operating units.

create or replace function public.commercial_owner_set_access_policy(
  p_scope_type text,
  p_scope_id uuid,
  p_capability_key text,
  p_is_allowed boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_exists boolean;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode='42501';
  end if;
  if p_scope_type not in ('reseller','tenant') or p_scope_id is null or p_is_allowed is null then
    raise exception 'invalid policy target or value' using errcode='22023';
  end if;
  if p_scope_type='reseller' then
    select exists(select 1 from commercial.resellers where id=p_scope_id) into v_exists;
  else
    select exists(select 1 from commercial.business_tenants where id=p_scope_id) into v_exists;
  end if;
  if not v_exists then raise exception 'policy target not found' using errcode='22023'; end if;

  if (p_scope_type='reseller' and p_capability_key not in (
    'reseller.view_companies','reseller.view_grants','reseller.create_companies','reseller.view_finance',
    'reseller.report_collections','reseller.manage_customer_pricing'
  )) or (p_scope_type='tenant' and p_capability_key not in (
    'tenant.view_dashboard','tenant.manage_profile','tenant.manage_members',
    'tenant.manage_branches','tenant.manage_catalog','tenant.manage_orders',
    'tenant.view_finance','tenant.view_reports','tenant.manage_integrations',
    'tenant.manage_restaurants','tenant.manage_delivery',
    'tenant.restaurant_checkout_pilot','tenant.digital_menu_pilot'
  )) then
    raise exception 'capability is not in the approved permission catalog' using errcode='22023';
  end if;

  insert into commercial.owner_access_policies(scope_type,scope_id,capability_key,is_allowed,updated_by)
  values(p_scope_type,p_scope_id,p_capability_key,p_is_allowed,auth.uid())
  on conflict(scope_type,scope_id,capability_key) do update
    set is_allowed=excluded.is_allowed,updated_by=excluded.updated_by,updated_at=now();

  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'owner_access_policy_changed','owner_access_policies',p_scope_id,
    jsonb_build_object('scope_type',p_scope_type,'capability_key',p_capability_key,'is_allowed',p_is_allowed));
end;
$function$;

revoke all on function public.commercial_owner_set_access_policy(text,uuid,text,boolean) from public, anon;
grant execute on function public.commercial_owner_set_access_policy(text,uuid,text,boolean) to authenticated;


-- Separate permission for catalog editing. Checkout remains separately controlled by
-- tenant.restaurant_checkout_pilot. Neither permission grants branch creation or order administration.
create or replace function private.restaurant_tenant_menu_is_entitled(
  p_restaurant_organization_id uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_tenant_bound boolean;
begin
  if p_restaurant_organization_id is null then
    return false;
  end if;

  -- Any current or historical tenant binding removes the direct-marketplace fallback.
  select exists(
    select 1 from commercial.tenant_organization_links x
    where x.organization_id=p_restaurant_organization_id and x.unit_type='restaurant'
    union all
    select 1 from commercial.tenant_branches b
    where b.branch_organization_id=p_restaurant_organization_id
    union all
    select 1 from commercial.business_tenants t
    where t.mapped_organization_id=p_restaurant_organization_id
  ) into v_tenant_bound;

  -- Standalone marketplace restaurants keep their existing organization-role workflow.
  if not v_tenant_bound then
    return true;
  end if;

  -- Tenant-linked brand restaurants and branches require an active, correctly scoped
  -- digital-menu license plus the dedicated catalog-pilot permission.
  return exists(
    select 1
    from (
      select x.tenant_id,false as is_branch
      from commercial.tenant_organization_links x
      where x.organization_id=p_restaurant_organization_id
        and x.unit_type='restaurant' and x.status='active'
      union all
      select t.id,false as is_branch
      from commercial.business_tenants t
      where t.mapped_organization_id=p_restaurant_organization_id
        and t.status='active'
      union all
      select b.tenant_id,true as is_branch
      from commercial.tenant_branches b
      join commercial.tenant_organization_links x
        on x.tenant_id=b.tenant_id
       and x.organization_id=b.brand_organization_id
       and x.unit_type='restaurant'
       and x.status='active'
      where b.branch_organization_id=p_restaurant_organization_id
        and b.branch_status='active'
    ) mapping
    join commercial.business_tenants t on t.id=mapping.tenant_id
    join commercial.tenant_licenses l on l.tenant_id=t.id
    join commercial.products p on p.id=l.product_id
    join commercial.license_entitlements le on le.license_id=l.id
    where t.status='active'
      and p.code in ('digital_menu','maaref_core')
      and p.lifecycle_status in ('pilot','available')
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
      and private.commercial_scope_access_allowed(
        'tenant',t.id,'tenant.digital_menu_pilot'
      )
      and (
        (t.source_type='direct' and t.reseller_id is null and l.reseller_id is null)
        or
        (t.source_type='reseller' and t.reseller_id is not null
          and l.reseller_id=t.reseller_id
          and exists(
            select 1 from commercial.resellers rs
            where rs.id=t.reseller_id and rs.status='active'
              and (rs.contract_starts_at is null or rs.contract_starts_at<=now())
              and (rs.contract_ends_at is null or rs.contract_ends_at>=now())
          )
          and exists(
            select 1 from commercial.reseller_product_grants rpg
            where rpg.reseller_id=t.reseller_id and rpg.product_id=p.id
              and rpg.revoked_at is null and rpg.valid_from<=now()
              and (rpg.valid_until is null or rpg.valid_until>=now())
          ))
      )
  );
end;
$function$;

revoke all on function private.restaurant_tenant_menu_is_entitled(uuid) from public,anon,authenticated;
grant execute on function private.restaurant_tenant_menu_is_entitled(uuid) to authenticated;

-- Read-only UI preflight. RLS remains authoritative for every write.
create or replace function public.restaurant_menu_management_status(
  p_restaurant_organization_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
     or not exists(
       select 1 from public.organizations
       where id=p_restaurant_organization_id and account_type='restaurant'
     ) then
    raise exception 'Restaurant manager access required' using errcode='42501';
  end if;

  return jsonb_build_object(
    'can_manage_menu',
    private.restaurant_tenant_menu_is_entitled(p_restaurant_organization_id)
  );
end;
$function$;

revoke all on function public.restaurant_menu_management_status(uuid) from public,anon;
grant execute on function public.restaurant_menu_management_status(uuid) to authenticated;

-- Preserve the existing manager membership check while adding the tenant license gate.
drop policy if exists "Restaurant managers manage menu" on public.restaurant_menu_items;
create policy "Restaurant managers manage entitled menu"
on public.restaurant_menu_items
for all to authenticated
using (
  exists(
    select 1 from public.organizations o
    where o.id=restaurant_menu_items.organization_id and o.account_type='restaurant'
  )
  and exists(
    select 1 from public.memberships m
    where m.organization_id=restaurant_menu_items.organization_id
      and m.user_id=(select auth.uid())
      and m.member_role in ('owner','admin','manager')
  )
  and private.restaurant_tenant_menu_is_entitled(restaurant_menu_items.organization_id)
)
with check (
  exists(
    select 1 from public.organizations o
    where o.id=restaurant_menu_items.organization_id and o.account_type='restaurant'
  )
  and exists(
    select 1 from public.memberships m
    where m.organization_id=restaurant_menu_items.organization_id
      and m.user_id=(select auth.uid())
      and m.member_role in ('owner','admin','manager')
  )
  and private.restaurant_tenant_menu_is_entitled(restaurant_menu_items.organization_id)
);
