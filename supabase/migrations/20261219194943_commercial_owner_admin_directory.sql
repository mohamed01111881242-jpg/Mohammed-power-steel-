-- Owner control-center directory: direct companies, reseller companies and Maaref products.
-- Feature branch only. No production database changes.

begin;

create or replace function public.commercial_owner_admin_directory()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;

  select pg_catalog.jsonb_build_object(
    'direct_companies',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'tenant_id',t.id,'display_name',t.display_name,'status',t.status,
        'contact_email',t.contact_email,'contact_phone',t.contact_phone,
        'mapped_organization_id',t.mapped_organization_id,'created_at',t.created_at,
        'licenses',coalesce((
          select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
            'license_id',l.id,'product_id',p.id,'product_code',p.code,
            'product_name',p.name,'product_status',p.lifecycle_status,
            'plan_id',pl.id,'plan_name',pl.name,'license_status',l.status,
            'starts_at',l.starts_at,'ends_at',l.ends_at,'grace_ends_at',l.grace_ends_at,
            'purchased_price',l.purchased_price,'currency',l.currency,
            'collection_mode_snapshot',l.collection_mode_snapshot
          ) order by l.created_at desc)
          from commercial.tenant_licenses l
          join commercial.products p on p.id=l.product_id
          join commercial.product_plans pl on pl.id=l.plan_id and pl.product_id=l.product_id
          where l.tenant_id=t.id
        ),'[]'::jsonb)
      ) order by t.created_at desc)
      from commercial.business_tenants t
      where t.source_type='direct' and t.reseller_id is null
    ),'[]'::jsonb),
    'reseller_companies',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'tenant_id',t.id,'display_name',t.display_name,'status',t.status,
        'contact_email',t.contact_email,'contact_phone',t.contact_phone,
        'mapped_organization_id',t.mapped_organization_id,'created_at',t.created_at,
        'reseller_id',r.id,'reseller_name',r.legal_name,'reseller_status',r.status,
        'licenses',coalesce((
          select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
            'license_id',l.id,'product_id',p.id,'product_code',p.code,
            'product_name',p.name,'product_status',p.lifecycle_status,
            'plan_id',pl.id,'plan_name',pl.name,'license_status',l.status,
            'starts_at',l.starts_at,'ends_at',l.ends_at,'grace_ends_at',l.grace_ends_at,
            'purchased_price',l.purchased_price,'currency',l.currency,
            'collection_mode_snapshot',l.collection_mode_snapshot
          ) order by l.created_at desc)
          from commercial.tenant_licenses l
          join commercial.products p on p.id=l.product_id
          join commercial.product_plans pl on pl.id=l.plan_id and pl.product_id=l.product_id
          where l.tenant_id=t.id
        ),'[]'::jsonb)
      ) order by t.created_at desc)
      from commercial.business_tenants t
      join commercial.resellers r on r.id=t.reseller_id
      where t.source_type='reseller' and t.reseller_id is not null
    ),'[]'::jsonb),
    'resellers',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'reseller_id',r.id,'legal_name',r.legal_name,'status',r.status,
        'collection_mode',r.collection_mode,'contract_starts_at',r.contract_starts_at,
        'contract_ends_at',r.contract_ends_at,
        'company_count',(select count(*) from commercial.business_tenants t where t.reseller_id=r.id)
      ) order by r.created_at desc)
      from commercial.resellers r
    ),'[]'::jsonb),
    'products',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'product_id',p.id,'code',p.code,'name',p.name,'description',p.description,
        'lifecycle_status',p.lifecycle_status,
        'active_licenses',(select count(*) from commercial.tenant_licenses l
          where l.product_id=p.id and l.status in ('trialing','active','grace')),
        'all_licenses',(select count(*) from commercial.tenant_licenses l where l.product_id=p.id)
      ) order by p.name)
      from commercial.products p
    ),'[]'::jsonb)
  ) into v_result;

  return v_result;
end;
$$;

revoke all on function public.commercial_owner_admin_directory() from public, anon, authenticated;
grant execute on function public.commercial_owner_admin_directory() to authenticated;

commit;
