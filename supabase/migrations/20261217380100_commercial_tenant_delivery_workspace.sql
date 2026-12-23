-- Tenant-scoped delivery company workspace: courier roster and delivery coverage.
-- Existing organization-level RLS remains in force for service-area writes.
-- No customer addresses or courier GPS coordinates are exposed by these RPCs.
begin;

create or replace function public.commercial_tenant_delivery_dashboard(
 p_tenant_id uuid,p_organization_id uuid
) returns jsonb
language plpgsql security definer set search_path = ''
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
 if not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.manage_delivery') then
  raise exception 'delivery management has not been delegated by the platform owner' using errcode='42501';
 end if;
 if not exists(
  select 1 from commercial.tenant_licenses l
  join commercial.products p on p.id=l.product_id
  join commercial.license_entitlements le on le.license_id=l.id
  where l.tenant_id=p_tenant_id and p.code='private_delivery_ops'
   and p.lifecycle_status in ('pilot','available')
   and l.status in ('trialing','active','grace')
   and (l.starts_at is null or l.starts_at<=now())
   and (l.ends_at is null or l.ends_at>now() or (l.status='grace' and l.grace_ends_at>now()))
   and (l.grace_ends_at is null or l.grace_ends_at>now())
   and le.entitlement_key='delivery_companies.max'
   and case when jsonb_typeof(le.entitlement_value)='number' then (le.entitlement_value #>> '{}')::integer else 0 end > 0
 ) then raise exception 'an active delivery operations license is required' using errcode='42501'; end if;
 if not exists(
  select 1 from commercial.tenant_organization_links x
  join public.organizations o on o.id=x.organization_id
  where x.tenant_id=p_tenant_id and x.organization_id=p_organization_id
   and x.unit_type='delivery_company' and x.status='active'
   and o.account_type='delivery_company'
 ) then raise exception 'delivery company is not linked to this tenant' using errcode='42501'; end if;

 select jsonb_build_object(
  'tenant_id',p_tenant_id,'organization_id',o.id,'name',o.name,'city',o.city,
  'phone',o.phone,'is_listed',o.is_listed,
  'service_areas',coalesce((
   select jsonb_agg(jsonb_build_object('id',a.id,'city',a.city,'district',a.district,
    'service_type',a.service_type,'base_fee_egp',a.base_fee_egp,
    'estimated_minutes',a.estimated_minutes,'is_active',a.is_active)
    order by a.city,a.district)
   from public.delivery_service_areas a where a.organization_id=o.id
  ),'[]'::jsonb),
  'couriers',coalesce((
   select jsonb_agg(jsonb_build_object(
    'user_id',c.courier_user_id,'display_name',c.display_name,'phone',c.phone,
    'vehicle_type',c.vehicle_type,'vehicle_model',c.vehicle_model,
    'vehicle_color',c.vehicle_color,'vehicle_plate',c.vehicle_plate,
    'service_areas',c.service_areas,'company_notes',c.company_notes,
    'company_status',c.company_status,'is_available',coalesce(pr.is_available,false),
    'current_city',pr.current_city,'last_seen_at',pr.last_seen_at
   ) order by c.display_name)
   from public.delivery_courier_profiles c
   left join public.delivery_courier_presence pr
    on pr.organization_id=c.organization_id and pr.user_id=c.courier_user_id
   where c.organization_id=o.id
  ),'[]'::jsonb),
  'active_assignments',(
   select count(*) from public.delivery_courier_assignments a
   where a.provider_organization_id=o.id
    and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')
  )
 ) into v_result
 from public.organizations o where o.id=p_organization_id;
 return v_result;
end;
$$;

create or replace function public.commercial_tenant_update_courier_status(
 p_tenant_id uuid,p_organization_id uuid,p_courier_user_id uuid,p_company_status text
) returns void
language plpgsql security definer set search_path = ''
as $$
declare v_role text; v_before text;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 if p_company_status not in ('active','suspended') then
  raise exception 'invalid courier status' using errcode='22023';
 end if;
 select m.member_role into v_role
 from commercial.tenant_memberships m
 join commercial.business_tenants t on t.id=m.tenant_id
 where m.tenant_id=p_tenant_id and m.user_id=auth.uid()
  and m.membership_status='active' and t.status='active'
  and m.member_role in ('owner','admin')
 limit 1;
 if v_role is null or not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.manage_delivery') then
  raise exception 'company delivery management permission required' using errcode='42501';
 end if;
 if not exists(
  select 1 from commercial.tenant_licenses l
  join commercial.products p on p.id=l.product_id
  join commercial.license_entitlements le on le.license_id=l.id
  where l.tenant_id=p_tenant_id and p.code='private_delivery_ops'
   and p.lifecycle_status in ('pilot','available')
   and l.status in ('trialing','active','grace')
   and (l.starts_at is null or l.starts_at<=now())
   and (l.ends_at is null or l.ends_at>now() or (l.status='grace' and l.grace_ends_at>now()))
   and (l.grace_ends_at is null or l.grace_ends_at>now())
   and le.entitlement_key='delivery_companies.max'
   and case when jsonb_typeof(le.entitlement_value)='number' then (le.entitlement_value #>> '{}')::integer else 0 end > 0
 ) then raise exception 'an active delivery operations license is required' using errcode='42501'; end if;
 if not exists(select 1 from commercial.tenant_organization_links x
  where x.tenant_id=p_tenant_id and x.organization_id=p_organization_id
   and x.unit_type='delivery_company' and x.status='active') then
  raise exception 'delivery company is not linked to this tenant' using errcode='42501';
 end if;
 select c.company_status into v_before
 from public.delivery_courier_profiles c
 where c.organization_id=p_organization_id and c.courier_user_id=p_courier_user_id
 for update;
 if v_before is null then raise exception 'courier profile not found for this delivery company' using errcode='22023'; end if;
 update public.delivery_courier_profiles
 set company_status=p_company_status,updated_at=now()
 where organization_id=p_organization_id and courier_user_id=p_courier_user_id;
 insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
 values(auth.uid(),'tenant_delivery_courier_status_changed','delivery_courier_profiles',p_courier_user_id,
  jsonb_build_object('tenant_id',p_tenant_id,'organization_id',p_organization_id,
   'before',v_before,'after',p_company_status));
end;
$$;


-- Existing organization RLS allows its managers to edit service areas. For commercial
-- tenant-linked delivery organizations, enforce the commercial delegation and license too.
create or replace function commercial.guard_tenant_delivery_area_mutation()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_org_id uuid; v_tenant_id uuid;
begin
 v_org_id:=case when tg_op='DELETE' then old.organization_id else new.organization_id end;
 select x.tenant_id into v_tenant_id
 from commercial.tenant_organization_links x
 where x.organization_id=v_org_id and x.unit_type='delivery_company' and x.status='active'
 limit 1;
 if v_tenant_id is not null then
  if auth.uid() is null
   or not exists(select 1 from commercial.tenant_memberships m
    join commercial.business_tenants t on t.id=m.tenant_id
    where m.tenant_id=v_tenant_id and m.user_id=auth.uid()
     and m.membership_status='active' and t.status='active'
     and m.member_role in ('owner','admin'))
   or not private.commercial_scope_access_allowed('tenant',v_tenant_id,'tenant.manage_delivery') then
   raise exception 'company delivery management permission required' using errcode='42501';
  end if;
  if not exists(
   select 1 from commercial.tenant_licenses l
   join commercial.products p on p.id=l.product_id
   join commercial.license_entitlements le on le.license_id=l.id
   where l.tenant_id=v_tenant_id and p.code='private_delivery_ops'
    and p.lifecycle_status in ('pilot','available')
    and l.status in ('trialing','active','grace')
    and (l.starts_at is null or l.starts_at<=now())
    and (l.ends_at is null or l.ends_at>now() or (l.status='grace' and l.grace_ends_at>now()))
    and (l.grace_ends_at is null or l.grace_ends_at>now())
    and le.entitlement_key='delivery_companies.max'
    and case when jsonb_typeof(le.entitlement_value)='number' then (le.entitlement_value #>> '{}')::integer else 0 end > 0
  ) then raise exception 'an active delivery operations license is required' using errcode='42501'; end if;
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end;
$$;
revoke all on function commercial.guard_tenant_delivery_area_mutation() from public,anon,authenticated;
drop trigger if exists commercial_guard_tenant_delivery_area on public.delivery_service_areas;
create trigger commercial_guard_tenant_delivery_area
before insert or update or delete on public.delivery_service_areas
for each row execute function commercial.guard_tenant_delivery_area_mutation();

revoke all on function public.commercial_tenant_delivery_dashboard(uuid,uuid) from public,anon,authenticated;
revoke all on function public.commercial_tenant_update_courier_status(uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.commercial_tenant_delivery_dashboard(uuid,uuid) to authenticated;
grant execute on function public.commercial_tenant_update_courier_status(uuid,uuid,uuid,text) to authenticated;

commit;
