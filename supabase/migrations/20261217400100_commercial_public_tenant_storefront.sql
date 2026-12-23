-- Public tenant storefront with explicit owner publication and fail-closed licensing.
-- Feature branch only; public data is limited to listed restaurant units and available menu items.
begin;

create or replace function public.commercial_tenant_set_publication(
 p_tenant_id uuid,p_enabled boolean
) returns jsonb
language plpgsql security definer set search_path = ''
as $$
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
$$;

create or replace function public.commercial_public_tenant_storefront(
 p_slug text default null,p_host text default null
) returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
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
$$;

revoke all on function public.commercial_tenant_set_publication(uuid,boolean) from public,anon,authenticated;
revoke all on function public.commercial_public_tenant_storefront(text,text) from public,anon,authenticated;
grant execute on function public.commercial_tenant_set_publication(uuid,boolean) to authenticated;
grant execute on function public.commercial_public_tenant_storefront(text,text) to anon,authenticated;

commit;
