-- Tenant operating-unit registry and secure creation bridge to existing Maaref organizations.
-- Supports multiple restaurant and delivery-company units per commercial tenant.
-- Feature branch only; never apply to production before isolated database and RLS tests.
begin;

create table if not exists commercial.tenant_organization_links (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references commercial.business_tenants(id) on delete restrict,
  organization_id uuid not null unique references public.organizations(id) on delete restrict,
  unit_type text not null check (unit_type in ('restaurant','delivery_company')),
  status text not null default 'active' check (status in ('active','suspended','archived')),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(tenant_id,organization_id)
);
create index if not exists commercial_tenant_org_links_tenant_idx
  on commercial.tenant_organization_links(tenant_id,status,created_at desc);
alter table commercial.tenant_organization_links enable row level security;
revoke all on commercial.tenant_organization_links from public,anon,authenticated;

create or replace function public.commercial_owner_set_access_policy(
  p_scope_type text, p_scope_id uuid, p_capability_key text, p_is_allowed boolean
) returns void
language plpgsql security definer set search_path = ''
as $$
declare v_exists boolean;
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
    'tenant.manage_restaurants','tenant.manage_delivery'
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
$$;
revoke all on function public.commercial_owner_set_access_policy(text,uuid,text,boolean) from public,anon,authenticated;
grant execute on function public.commercial_owner_set_access_policy(text,uuid,text,boolean) to authenticated;

create or replace function public.commercial_tenant_create_operating_unit(
  p_tenant_id uuid,
  p_unit_type text,
  p_name text,
  p_description text default null,
  p_city text default null,
  p_phone text default null,
  p_whatsapp_phone text default null
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text;
  v_capability text;
  v_entitlement text;
  v_account_type text;
  v_limit integer;
  v_used integer;
  v_org_id uuid;
  v_name text:=btrim(coalesce(p_name,''));
begin
  if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
  if p_unit_type is null or p_unit_type not in ('restaurant','delivery_company') then
    raise exception 'unsupported operating unit type' using errcode='22023';
  end if;
  if char_length(v_name) not between 2 and 180 then
    raise exception 'unit name must contain 2 to 180 characters' using errcode='22023';
  end if;

  select m.member_role into v_role
  from commercial.tenant_memberships m
  join commercial.business_tenants t on t.id=m.tenant_id
  where m.tenant_id=p_tenant_id and m.user_id=auth.uid()
    and m.membership_status='active' and t.status='active'
    and m.member_role in ('owner','admin')
  limit 1 for update of m;
  if v_role is null then
    raise exception 'active company owner or administrator membership required' using errcode='42501';
  end if;

  -- Serialize unit creation per tenant so concurrent requests cannot exceed licensed limits.
  perform 1 from commercial.business_tenants t where t.id=p_tenant_id for update;

  if p_unit_type='restaurant' then
    v_capability:='tenant.manage_restaurants';
    v_entitlement:='restaurants.max';
    -- public.organizations.account_type has a constrained legacy vocabulary; the commercial link retains the precise restaurant unit_type.
    v_account_type:='company';
  else
    v_capability:='tenant.manage_delivery';
    v_entitlement:='delivery_companies.max';
    -- Keep the organization account type valid; delivery_company is recorded in commercial.tenant_organization_links.unit_type.
    v_account_type:='company';
  end if;
  if not private.commercial_scope_access_allowed('tenant',p_tenant_id,v_capability) then
    raise exception 'platform owner has not enabled this operating unit type' using errcode='42501';
  end if;

  select max(case when jsonb_typeof(le.entitlement_value)='number'
                  then (le.entitlement_value #>> '{}')::integer else 0 end)
  into v_limit
  from commercial.tenant_licenses l
  join commercial.products p on p.id=l.product_id
  join commercial.license_entitlements le on le.license_id=l.id
  where l.tenant_id=p_tenant_id and le.entitlement_key=v_entitlement
    and p.lifecycle_status in ('pilot','available')
    and ((p_unit_type='restaurant' and p.code in ('maaref_core','digital_menu'))
      or (p_unit_type='delivery_company' and p.code='private_delivery_ops'))
    and l.status in ('trialing','active','grace')
    and (l.starts_at is null or l.starts_at<=now())
    and (l.ends_at is null or l.ends_at>now() or (l.status='grace' and l.grace_ends_at>now()))
    and (l.grace_ends_at is null or l.grace_ends_at>now());

  if coalesce(v_limit,0)<=0 then
    raise exception 'the active company license does not include this operating-unit entitlement' using errcode='42501';
  end if;

  select count(*)::integer into v_used
  from commercial.tenant_organization_links x
  where x.tenant_id=p_tenant_id and x.unit_type=p_unit_type and x.status<>'archived';
  if v_used>=v_limit then
    raise exception 'operating-unit limit reached for this company license' using errcode='22023';
  end if;

  insert into public.organizations(
    name,account_type,description,city,phone,whatsapp_phone,created_by,is_listed,is_verified
  ) values (
    v_name,v_account_type,nullif(btrim(coalesce(p_description,'')),''),
    nullif(btrim(coalesce(p_city,'')),''),nullif(btrim(coalesce(p_phone,'')),''),
    nullif(btrim(coalesce(p_whatsapp_phone,'')),''),auth.uid(),false,false
  ) returning id into v_org_id;

  insert into public.memberships(organization_id,user_id,member_role)
  values(v_org_id,auth.uid(),case when v_role='owner' then 'owner' else 'admin' end);

  insert into commercial.tenant_organization_links(
    tenant_id,organization_id,unit_type,status,created_by
  ) values(p_tenant_id,v_org_id,p_unit_type,'active',auth.uid());

  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'tenant_operating_unit_created','tenant_organization_links',v_org_id,
    jsonb_build_object('tenant_id',p_tenant_id,'unit_type',p_unit_type,'account_type',v_account_type));

  return v_org_id;
end;
$$;

create or replace function public.commercial_tenant_dashboard(p_tenant_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_role text; v_result jsonb;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select m.member_role into v_role
 from commercial.tenant_memberships m
 join commercial.business_tenants t on t.id=m.tenant_id
 where m.tenant_id=p_tenant_id and m.user_id=auth.uid()
   and m.membership_status='active' and t.status='active'
   and m.member_role in ('owner','admin')
 limit 1;
 if v_role is null then raise exception 'active company owner or administrator membership required' using errcode='42501'; end if;
 if not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.view_dashboard') then
   raise exception 'company dashboard access has not been enabled by the platform owner' using errcode='42501';
 end if;

 select jsonb_build_object(
   'tenant_id',t.id,'legal_name',t.display_name,'source_type',t.source_type,
   'status',t.status,'member_role',v_role,'contact_email',t.contact_email,
   'contact_phone',t.contact_phone,'mapped_organization_id',t.mapped_organization_id,
   'branding',jsonb_build_object(
     'brand_name',coalesce(b.brand_name,t.display_name),'logo_url',b.logo_url,
     'primary_color',coalesce(b.primary_color,'#176b4a'),
     'accent_color',coalesce(b.accent_color,'#d5a94e'),
     'public_slug',b.public_slug,'custom_domain',b.custom_domain,
     'custom_domain_status',coalesce(b.custom_domain_status,'not_requested'),
     'public_enabled',coalesce(b.public_enabled,false)
   ),
   'can_manage_profile',private.commercial_scope_access_allowed('tenant',t.id,'tenant.manage_profile'),
   'can_manage_members',private.commercial_scope_access_allowed('tenant',t.id,'tenant.manage_members'),
   'can_manage_restaurants',private.commercial_scope_access_allowed('tenant',t.id,'tenant.manage_restaurants')
     and exists(select 1 from commercial.tenant_licenses l
       join commercial.license_entitlements le on le.license_id=l.id
       join commercial.products p on p.id=l.product_id
       where l.tenant_id=t.id and p.lifecycle_status in ('pilot','available')
         and p.code in ('maaref_core','digital_menu')
         and l.status in ('trialing','active','grace')
         and (l.starts_at is null or l.starts_at<=now())
         and (l.ends_at is null or l.ends_at>now() or (l.status='grace' and l.grace_ends_at>now()))
         and (l.grace_ends_at is null or l.grace_ends_at>now())
         and le.entitlement_key='restaurants.max'
         and case when jsonb_typeof(le.entitlement_value)='number' then (le.entitlement_value #>> '{}')::integer else 0 end >
           (select count(*) from commercial.tenant_organization_links x where x.tenant_id=t.id and x.unit_type='restaurant' and x.status<>'archived')),
   'can_manage_delivery',private.commercial_scope_access_allowed('tenant',t.id,'tenant.manage_delivery')
     and exists(select 1 from commercial.tenant_licenses l
       join commercial.license_entitlements le on le.license_id=l.id
       join commercial.products p on p.id=l.product_id
       where l.tenant_id=t.id and p.lifecycle_status in ('pilot','available')
         and p.code='private_delivery_ops'
         and l.status in ('trialing','active','grace')
         and (l.starts_at is null or l.starts_at<=now())
         and (l.ends_at is null or l.ends_at>now() or (l.status='grace' and l.grace_ends_at>now()))
         and (l.grace_ends_at is null or l.grace_ends_at>now())
         and le.entitlement_key='delivery_companies.max'
         and case when jsonb_typeof(le.entitlement_value)='number' then (le.entitlement_value #>> '{}')::integer else 0 end >
           (select count(*) from commercial.tenant_organization_links x where x.tenant_id=t.id and x.unit_type='delivery_company' and x.status<>'archived')),
   'operating_units',coalesce((
     select jsonb_agg(jsonb_build_object(
       'organization_id',x.organization_id,'unit_type',x.unit_type,'status',x.status,
       'name',o.name,'city',o.city,'phone',o.phone,'is_listed',o.is_listed
     ) order by x.created_at desc)
     from commercial.tenant_organization_links x
     join public.organizations o on o.id=x.organization_id
     where x.tenant_id=t.id
       and ((x.unit_type='restaurant' and private.commercial_scope_access_allowed('tenant',t.id,'tenant.manage_restaurants'))
         or (x.unit_type='delivery_company' and private.commercial_scope_access_allowed('tenant',t.id,'tenant.manage_delivery')))
   ),'[]'::jsonb),
   'licenses',coalesce((
     select jsonb_agg(jsonb_build_object(
       'license_id',l.id,'product_code',p.code,'product_name',p.name,
       'product_status',p.lifecycle_status,'plan_name',pp.name,'status',l.status,
       'starts_at',l.starts_at,'ends_at',l.ends_at,
       'entitlements',coalesce((
         select jsonb_object_agg(le.entitlement_key,le.entitlement_value)
         from commercial.license_entitlements le where le.license_id=l.id
       ),'{}'::jsonb)
     ) order by l.created_at desc)
     from commercial.tenant_licenses l
     join commercial.products p on p.id=l.product_id
     join commercial.product_plans pp on pp.id=l.plan_id
     where l.tenant_id=t.id
   ),'[]'::jsonb)
 ) into v_result
 from commercial.business_tenants t
 left join commercial.tenant_branding b on b.tenant_id=t.id
 where t.id=p_tenant_id;
 return v_result;
end;
$$;

revoke all on function public.commercial_tenant_create_operating_unit(uuid,text,text,text,text,text,text) from public,anon,authenticated;
grant execute on function public.commercial_tenant_create_operating_unit(uuid,text,text,text,text,text,text) to authenticated;
revoke all on function public.commercial_tenant_dashboard(uuid) from public,anon,authenticated;
grant execute on function public.commercial_tenant_dashboard(uuid) to authenticated;

commit;
