-- Guard both sides of delivery-area mutations when a row is moved between organizations.
-- Feature branch only; test on an isolated database before rollout.
begin;

create or replace function commercial.assert_tenant_delivery_area_write(p_organization_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant_id uuid;
begin
  if p_organization_id is null then
    raise exception 'delivery area organization is required' using errcode='22023';
  end if;

  select x.tenant_id into v_tenant_id
  from commercial.tenant_organization_links x
  where x.organization_id=p_organization_id
    and x.unit_type='delivery_company'
    and x.status='active'
  limit 1;

  if v_tenant_id is null then
    return;
  end if;

  if auth.uid() is null
    or not exists(
      select 1
      from commercial.tenant_memberships m
      join commercial.business_tenants t on t.id=m.tenant_id
      where m.tenant_id=v_tenant_id
        and m.user_id=auth.uid()
        and m.membership_status='active'
        and t.status='active'
        and m.member_role in ('owner','admin')
    )
    or not private.commercial_scope_access_allowed('tenant',v_tenant_id,'tenant.manage_delivery') then
    raise exception 'company delivery management permission required' using errcode='42501';
  end if;

  if not exists(
    select 1
    from commercial.tenant_licenses l
    join commercial.products p on p.id=l.product_id
    join commercial.license_entitlements le on le.license_id=l.id
    where l.tenant_id=v_tenant_id
      and p.code='private_delivery_ops'
      and p.lifecycle_status in ('pilot','available')
      and l.status in ('trialing','active','grace')
      and (l.starts_at is null or l.starts_at<=now())
      and (l.ends_at is null or l.ends_at>now() or (l.status='grace' and l.grace_ends_at>now()))
      and (l.grace_ends_at is null or l.grace_ends_at>now())
      and le.entitlement_key='delivery_companies.max'
      and case when jsonb_typeof(le.entitlement_value)='number'
        then (le.entitlement_value #>> '{}')::integer else 0 end > 0
  ) then
    raise exception 'an active delivery operations license is required' using errcode='42501';
  end if;
end;
$$;

create or replace function commercial.guard_tenant_delivery_area_mutation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- On UPDATE, protect the source organization as well as the destination.
  -- Otherwise a manager could move a protected row out of a tenant-owned company.
  if tg_op <> 'INSERT' then
    perform commercial.assert_tenant_delivery_area_write(old.organization_id);
  end if;

  if tg_op <> 'DELETE' then
    perform commercial.assert_tenant_delivery_area_write(new.organization_id);
  end if;

  if tg_op='DELETE' then
    return old;
  end if;
  return new;
end;
$$;

revoke all on function commercial.assert_tenant_delivery_area_write(uuid) from public,anon,authenticated;
revoke all on function commercial.guard_tenant_delivery_area_mutation() from public,anon,authenticated;

drop trigger if exists commercial_guard_tenant_delivery_area on public.delivery_service_areas;
create trigger commercial_guard_tenant_delivery_area
before insert or update or delete on public.delivery_service_areas
for each row execute function commercial.guard_tenant_delivery_area_mutation();

commit;
