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
  if p_restaurant_organization_id is null or auth.uid() is null
     or not exists(
       select 1 from public.memberships m
       where m.organization_id=p_restaurant_organization_id
         and m.user_id=(select auth.uid())
         and m.member_role in ('owner','admin','manager')
     ) then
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

-- Public tenant storefront must honor the catalog capability as well as the license.
-- Replacing this function preserves its existing anon/authenticated/service_role ACL.
create or replace function public.commercial_public_tenant_storefront(
  p_slug text default null::text,
  p_host text default null::text
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare v_result jsonb;
begin
 if (nullif(lower(btrim(coalesce(p_slug,''))),'') is null)
    = (nullif(lower(btrim(coalesce(p_host,''))),'') is null) then
  raise exception 'provide exactly one public slug or verified host' using errcode='22023';
 end if;

 select jsonb_build_object(
  'brand_name',coalesce(b.brand_name,t.display_name),
  'logo_url',b.logo_url,'primary_color',b.primary_color,'accent_color',b.accent_color,
  'public_slug',b.public_slug,
  'restaurants',coalesce((
   select jsonb_agg(jsonb_build_object(
    'organization_id',o.id,'name',o.name,'description',o.description,
    'city',o.city,'phone',o.phone,
    'menu',coalesce((
     select jsonb_agg(jsonb_build_object(
      'id',mi.id,'name',mi.name,'description',mi.description,
      'category',mi.category,'price_egp',mi.price_egp,
      'image_url',mi.image_url,'price_options',mi.price_options,'addons',mi.addons
     ) order by mi.display_order,mi.name)
     from public.restaurant_menu_items mi
     where mi.organization_id=o.id and mi.is_available=true
    ),'[]'::jsonb)
   ) order by o.name)
   from (
    select x.organization_id from commercial.tenant_organization_links x
    where x.tenant_id=t.id and x.unit_type='restaurant' and x.status='active'
    union
    select br.branch_organization_id from commercial.tenant_branches br
    where br.tenant_id=t.id and br.branch_status='active'
   ) visible_restaurants
   join public.organizations o on o.id=visible_restaurants.organization_id
   where o.account_type='restaurant' and o.is_listed=true
    and exists(select 1 from public.restaurant_menu_items mi
      where mi.organization_id=o.id and mi.is_available=true)
  ),'[]'::jsonb)
 ) into v_result
 from commercial.business_tenants t
 join commercial.tenant_branding b on b.tenant_id=t.id
 where t.status='active' and b.public_enabled=true
  and (
   (nullif(lower(btrim(coalesce(p_slug,''))),'') is not null
    and lower(b.public_slug)=lower(btrim(p_slug)))
   or
   (nullif(lower(btrim(coalesce(p_host,''))),'') is not null
    and b.custom_domain_status='verified'
    and lower(b.custom_domain)=lower(btrim(p_host)))
  )
  and private.commercial_scope_access_allowed(
    'tenant',t.id,'tenant.digital_menu_pilot'
  )
  and exists(
   select 1 from commercial.tenant_licenses l
   join commercial.products p on p.id=l.product_id
   join commercial.license_entitlements le on le.license_id=l.id
   where l.tenant_id=t.id and p.code in ('maaref_core','digital_menu')
    and p.lifecycle_status in ('pilot','available')
    and l.status in ('trialing','active','grace')
    and (l.starts_at is null or l.starts_at<=now())
    and (l.ends_at is null or l.ends_at>now() or (l.status='grace' and l.grace_ends_at>now()))
    and (l.grace_ends_at is null or l.grace_ends_at>now())
    and le.entitlement_key='restaurants.max'
    and case when jsonb_typeof(le.entitlement_value)='number'
      then (le.entitlement_value #>> '{}')::integer else 0 end > 0
  );
 return v_result;
end;
$function$;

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


-- Read-only branch inventory is available to the tenant owner/admin during the menu pilot.
create or replace function public.commercial_tenant_restaurant_branches_readonly(
  p_tenant_id uuid,
  p_brand_organization_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_role text; v_result jsonb;
begin
 if auth.uid() is null then
  raise exception 'authentication required' using errcode='42501';
 end if;
 select m.member_role into v_role
 from commercial.tenant_memberships m
 join commercial.business_tenants t on t.id=m.tenant_id
 where m.tenant_id=p_tenant_id and m.user_id=auth.uid()
  and m.membership_status='active' and t.status='active'
  and m.member_role in ('owner','admin')
 limit 1;
 if v_role is null
   or not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.view_dashboard')
   or not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.digital_menu_pilot') then
  raise exception 'tenant menu dashboard access required' using errcode='42501';
 end if;
 if not exists(
  select 1 from commercial.tenant_organization_links x
  join public.organizations o on o.id=x.organization_id
  where x.tenant_id=p_tenant_id and x.organization_id=p_brand_organization_id
   and x.unit_type='restaurant' and x.status='active' and o.account_type='restaurant'
 ) then
  raise exception 'brand restaurant is not linked to this tenant' using errcode='42501';
 end if;

 select jsonb_build_object(
  'tenant_id',p_tenant_id,
  'brand_organization_id',p_brand_organization_id,
  'branches',coalesce((
   select jsonb_agg(jsonb_build_object(
    'branch_organization_id',b.branch_organization_id,
    'name',o.name,'city',o.city,'phone',o.phone,'is_listed',o.is_listed,
    'status',b.branch_status,
    'menu_item_count',(select count(*) from public.restaurant_menu_items mi where mi.organization_id=o.id),
    'has_pickup_location',exists(select 1 from public.restaurant_pickup_locations pl where pl.restaurant_organization_id=o.id),
    'weekly_hours_count',(select count(*) from public.restaurant_operating_hours h where h.restaurant_organization_id=o.id)
   ) order by o.name)
   from commercial.tenant_branches b
   join public.organizations o on o.id=b.branch_organization_id
   where b.tenant_id=p_tenant_id and b.brand_organization_id=p_brand_organization_id
  ),'[]'::jsonb)
 ) into v_result;
 return v_result;
end;
$function$;

revoke all on function public.commercial_tenant_restaurant_branches_readonly(uuid,uuid) from public,anon;
grant execute on function public.commercial_tenant_restaurant_branches_readonly(uuid,uuid) to authenticated,service_role;
revoke execute on function public.commercial_tenant_restaurant_branches_readonly(uuid,uuid) from anon;

-- Publication must require both the profile permission and the digital-menu catalog capability.
create or replace function public.commercial_tenant_set_publication(
  p_tenant_id uuid,
  p_enabled boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_role text; v_brand commercial.tenant_branding%rowtype; v_result jsonb;
begin
 if auth.uid() is null then
  raise exception 'authentication required' using errcode='42501';
 end if;
 if p_enabled is null then
  raise exception 'publication state is required' using errcode='22023';
 end if;
 select m.member_role into v_role
 from commercial.tenant_memberships m
 join commercial.business_tenants t on t.id=m.tenant_id
 where m.tenant_id=p_tenant_id and m.user_id=auth.uid()
  and m.membership_status='active' and t.status='active'
  and m.member_role='owner'
 limit 1 for update of m;
 if v_role is null then
  raise exception 'active company owner membership required' using errcode='42501';
 end if;
 perform 1 from commercial.business_tenants t where t.id=p_tenant_id for update;
 select * into v_brand from commercial.tenant_branding b
 where b.tenant_id=p_tenant_id for update;
 if not found then
  raise exception 'save company branding and a public slug before publishing' using errcode='22023';
 end if;

 if p_enabled then
  if not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.manage_profile') then
   raise exception 'public publishing has not been enabled by the platform owner' using errcode='42501';
  end if;
  if not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.digital_menu_pilot') then
   raise exception 'digital menu publishing has not been enabled by the platform owner' using errcode='42501';
  end if;
  if v_brand.public_slug is null and not (v_brand.custom_domain is not null and v_brand.custom_domain_status='verified') then
   raise exception 'a public slug or verified custom domain is required before publishing' using errcode='22023';
  end if;
  if not exists(
   select 1 from commercial.tenant_licenses l
   join commercial.products p on p.id=l.product_id
   join commercial.license_entitlements le on le.license_id=l.id
   where l.tenant_id=p_tenant_id
    and p.code in ('maaref_core','digital_menu')
    and p.lifecycle_status in ('pilot','available')
    and l.status in ('trialing','active','grace')
    and (l.starts_at is null or l.starts_at<=now())
    and (l.ends_at is null or l.ends_at>now() or (l.status='grace' and l.grace_ends_at>now()))
    and (l.grace_ends_at is null or l.grace_ends_at>now())
    and le.entitlement_key='restaurants.max'
    and case when jsonb_typeof(le.entitlement_value)='number'
      then (le.entitlement_value #>> '{}')::integer else 0 end > 0
  ) then
   raise exception 'an eligible active restaurant/menu license is required' using errcode='42501';
  end if;
  if not exists(
   select 1 from commercial.tenant_organization_links x
   join public.organizations o on o.id=x.organization_id
   where x.tenant_id=p_tenant_id and x.unit_type='restaurant'
    and x.status='active' and o.account_type='restaurant' and o.is_listed=true
    and exists(select 1 from public.restaurant_menu_items mi
      where mi.organization_id=o.id and mi.is_available=true)
  ) then
   raise exception 'publish at least one listed restaurant with an available menu item' using errcode='22023';
  end if;
 end if;

 update commercial.tenant_branding
 set public_enabled=p_enabled,updated_at=now()
 where tenant_id=p_tenant_id
 returning jsonb_build_object(
  'tenant_id',tenant_id,'public_enabled',public_enabled,
  'public_slug',public_slug,'custom_domain',custom_domain,
  'custom_domain_status',custom_domain_status
 ) into v_result;

 insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
 values(auth.uid(),case when p_enabled then 'tenant_publication_enabled' else 'tenant_publication_disabled' end,
  'tenant_branding',p_tenant_id,v_result);
 return v_result;
end;
$function$;

revoke all on function public.commercial_tenant_set_publication(uuid,boolean) from public,anon;
grant execute on function public.commercial_tenant_set_publication(uuid,boolean) to authenticated,service_role;
revoke execute on function public.commercial_tenant_set_publication(uuid,boolean) from anon;
