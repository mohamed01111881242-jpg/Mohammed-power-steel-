-- Direct-company portal foundation: tenant branding, domain requests and a permission-gated dashboard.
-- Feature branch only. Do not apply to production before isolated database/RLS/RPC tests.
begin;

create table if not exists commercial.tenant_branding (
  tenant_id uuid primary key references commercial.business_tenants(id) on delete restrict,
  brand_name text check (brand_name is null or char_length(btrim(brand_name)) between 2 and 120),
  logo_url text,
  primary_color text not null default '#176b4a' check (primary_color ~ '^#[0-9A-Fa-f]{6}$'),
  accent_color text not null default '#d5a94e' check (accent_color ~ '^#[0-9A-Fa-f]{6}$'),
  public_slug text,
  custom_domain text,
  custom_domain_status text not null default 'not_requested'
    check (custom_domain_status in ('not_requested','pending_verification','verified','rejected')),
  public_enabled boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (logo_url is null or (logo_url like 'https://%' and char_length(logo_url) <= 2048)),
  check (public_slug is null or public_slug ~ '^[a-z0-9](?:[a-z0-9-]{1,58}[a-z0-9])?$'),
  check (custom_domain is null or (
    custom_domain = lower(custom_domain)
    and custom_domain ~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$'
  )),
  check (custom_domain is not null or custom_domain_status = 'not_requested'),
  check (custom_domain_status <> 'verified' or custom_domain is not null)
);

create unique index if not exists commercial_tenant_branding_slug_uq
  on commercial.tenant_branding(lower(public_slug)) where public_slug is not null;
create unique index if not exists commercial_tenant_branding_domain_uq
  on commercial.tenant_branding(lower(custom_domain)) where custom_domain is not null;

alter table commercial.tenant_branding enable row level security;
revoke all on commercial.tenant_branding from public, anon, authenticated;

create or replace function public.commercial_tenant_dashboard()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant_id uuid;
  v_role text;
  v_result jsonb;
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode='42501';
  end if;

  select m.tenant_id, m.member_role
    into v_tenant_id, v_role
  from commercial.tenant_memberships m
  join commercial.business_tenants t on t.id=m.tenant_id
  where m.user_id=auth.uid()
    and m.membership_status='active'
    and t.status='active'
    and m.member_role in ('owner','admin')
  order by case m.member_role when 'owner' then 0 else 1 end, m.created_at desc
  limit 1;

  if v_tenant_id is null then
    raise exception 'active company owner or administrator membership required' using errcode='42501';
  end if;
  if not private.commercial_scope_access_allowed('tenant',v_tenant_id,'tenant.view_dashboard') then
    raise exception 'company dashboard access has not been enabled by the platform owner' using errcode='42501';
  end if;

  select jsonb_build_object(
    'tenant_id',t.id,
    'legal_name',t.display_name,
    'source_type',t.source_type,
    'status',t.status,
    'member_role',v_role,
    'contact_email',t.contact_email,
    'contact_phone',t.contact_phone,
    'mapped_organization_id',t.mapped_organization_id,
    'branding',jsonb_build_object(
      'brand_name',coalesce(b.brand_name,t.display_name),
      'logo_url',b.logo_url,
      'primary_color',coalesce(b.primary_color,'#176b4a'),
      'accent_color',coalesce(b.accent_color,'#d5a94e'),
      'public_slug',b.public_slug,
      'custom_domain',b.custom_domain,
      'custom_domain_status',coalesce(b.custom_domain_status,'not_requested'),
      'public_enabled',coalesce(b.public_enabled,false)
    ),
    'can_manage_profile',private.commercial_scope_access_allowed('tenant',t.id,'tenant.manage_profile'),
    'can_manage_members',private.commercial_scope_access_allowed('tenant',t.id,'tenant.manage_members'),
    'licenses',coalesce((
      select jsonb_agg(jsonb_build_object(
        'license_id',l.id,
        'product_code',p.code,
        'product_name',p.name,
        'product_status',p.lifecycle_status,
        'plan_name',pp.name,
        'status',l.status,
        'starts_at',l.starts_at,
        'ends_at',l.ends_at,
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
  where t.id=v_tenant_id;

  return v_result;
end;
$$;

create or replace function public.commercial_tenant_update_branding(
  p_brand_name text,
  p_logo_url text,
  p_primary_color text,
  p_accent_color text,
  p_public_slug text,
  p_custom_domain text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant_id uuid;
  v_role text;
  v_before jsonb;
  v_result jsonb;
  v_slug text:=nullif(lower(btrim(coalesce(p_public_slug,''))),'');
  v_domain text:=nullif(lower(btrim(coalesce(p_custom_domain,''))),'');
  v_logo text:=nullif(btrim(coalesce(p_logo_url,'')),'');
  v_brand text:=nullif(btrim(coalesce(p_brand_name,'')),'');
  v_primary text:=coalesce(nullif(btrim(p_primary_color),''),'#176b4a');
  v_accent text:=coalesce(nullif(btrim(p_accent_color),''),'#d5a94e');
begin
  if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;

  select m.tenant_id,m.member_role into v_tenant_id,v_role
  from commercial.tenant_memberships m
  join commercial.business_tenants t on t.id=m.tenant_id
  where m.user_id=auth.uid() and m.membership_status='active' and t.status='active'
    and m.member_role in ('owner','admin')
  order by case m.member_role when 'owner' then 0 else 1 end,m.created_at desc
  limit 1 for update of m;

  if v_tenant_id is null then raise exception 'active company owner or administrator membership required' using errcode='42501'; end if;
  if v_role<>'owner' then
    raise exception 'only the company owner may change company branding or domain settings' using errcode='42501';
  end if;
  if not private.commercial_scope_access_allowed('tenant',v_tenant_id,'tenant.manage_profile') then
    raise exception 'company profile management has not been enabled by the platform owner' using errcode='42501';
  end if;
  if v_brand is not null and char_length(v_brand) not between 2 and 120 then
    raise exception 'brand name must contain 2 to 120 characters' using errcode='22023';
  end if;
  if v_logo is not null and (v_logo not like 'https://%' or char_length(v_logo)>2048) then
    raise exception 'logo must be an HTTPS image URL' using errcode='22023';
  end if;
  if v_primary !~ '^#[0-9A-Fa-f]{6}$' or v_accent !~ '^#[0-9A-Fa-f]{6}$' then
    raise exception 'brand colors must be six-digit hex colors' using errcode='22023';
  end if;
  if v_slug is not null and v_slug !~ '^[a-z0-9]([a-z0-9-]{1,58}[a-z0-9])?$' then
    raise exception 'public slug must use 3 to 60 lowercase letters, numbers or hyphens' using errcode='22023';
  end if;
  if v_domain is not null and v_domain !~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$' then
    raise exception 'enter a valid domain name without protocol or path' using errcode='22023';
  end if;

  select jsonb_build_object('brand_name',b.brand_name,'logo_url',b.logo_url,
    'primary_color',b.primary_color,'accent_color',b.accent_color,
    'public_slug',b.public_slug,'custom_domain',b.custom_domain,
    'custom_domain_status',b.custom_domain_status)
  into v_before from commercial.tenant_branding b where b.tenant_id=v_tenant_id;

  insert into commercial.tenant_branding(
    tenant_id,brand_name,logo_url,primary_color,accent_color,public_slug,
    custom_domain,custom_domain_status,public_enabled
  ) values (
    v_tenant_id,v_brand,v_logo,v_primary,v_accent,v_slug,v_domain,
    case when v_domain is null then 'not_requested'
         when exists(select 1 from commercial.tenant_branding old where old.tenant_id=v_tenant_id and old.custom_domain=v_domain and old.custom_domain_status='verified') then 'verified'
         else 'pending_verification' end,
    false
  )
  on conflict(tenant_id) do update set
    brand_name=excluded.brand_name,
    logo_url=excluded.logo_url,
    primary_color=excluded.primary_color,
    accent_color=excluded.accent_color,
    public_slug=excluded.public_slug,
    custom_domain=excluded.custom_domain,
    custom_domain_status=case
      when excluded.custom_domain is null then 'not_requested'
      when commercial.tenant_branding.custom_domain=excluded.custom_domain
        then commercial.tenant_branding.custom_domain_status
      else 'pending_verification' end,
    public_enabled=false,
    updated_at=now();

  select jsonb_build_object('brand_name',brand_name,'logo_url',logo_url,
    'primary_color',primary_color,'accent_color',accent_color,
    'public_slug',public_slug,'custom_domain',custom_domain,
    'custom_domain_status',custom_domain_status,'public_enabled',public_enabled)
  into v_result from commercial.tenant_branding where tenant_id=v_tenant_id;

  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'tenant_branding_updated','business_tenants',v_tenant_id,
    jsonb_build_object('before',coalesce(v_before,'{}'::jsonb),'after',v_result));

  return v_result;
end;
$$;

revoke all on function public.commercial_tenant_dashboard() from public,anon,authenticated;
revoke all on function public.commercial_tenant_update_branding(text,text,text,text,text,text) from public,anon,authenticated;
grant execute on function public.commercial_tenant_dashboard() to authenticated;
grant execute on function public.commercial_tenant_update_branding(text,text,text,text,text,text) to authenticated;

commit;
