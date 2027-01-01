-- Enforce explicit delegated branch-management permission for tenant branch RPCs.
-- Forward-only security hardening; the hosted historical migration remains unchanged.
begin;

create or replace function public.commercial_tenant_create_branch(
 p_tenant_id uuid,p_brand_organization_id uuid,p_name text,p_city text,p_phone text
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_role text; v_branch_id uuid; v_branch_limit integer; v_used integer;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 if char_length(btrim(coalesce(p_name,''))) not between 2 and 180 then
  raise exception 'branch name must contain 2 to 180 characters' using errcode='22023';
 end if;
 select m.member_role into v_role
 from commercial.tenant_memberships m
 join commercial.business_tenants t on t.id=m.tenant_id
 where m.tenant_id=p_tenant_id and m.user_id=auth.uid()
  and m.membership_status='active' and t.status='active'
  and m.member_role in ('owner','admin')
 limit 1 for update of m;
 if v_role is null then raise exception 'active company owner or administrator membership required' using errcode='42501'; end if;
 if not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.manage_restaurants')
     or not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.manage_branches') then
  raise exception 'restaurant and branch management permissions have not both been delegated' using errcode='42501';
 end if;
 perform 1 from commercial.business_tenants t where t.id=p_tenant_id for update;
 if not exists(
  select 1 from commercial.tenant_organization_links x
  join public.organizations o on o.id=x.organization_id
  where x.tenant_id=p_tenant_id and x.organization_id=p_brand_organization_id
   and x.unit_type='restaurant' and x.status='active' and o.account_type='restaurant'
 ) then raise exception 'brand restaurant is not linked to this tenant' using errcode='42501'; end if;

 select coalesce(max(case when jsonb_typeof(le.entitlement_value)='number'
  then (le.entitlement_value #>> '{}')::integer else 0 end),0)
 into v_branch_limit
 from commercial.tenant_licenses l
 join commercial.products p on p.id=l.product_id
 join commercial.license_entitlements le on le.license_id=l.id
 where l.tenant_id=p_tenant_id and p.code in ('maaref_core','digital_menu')
  and p.lifecycle_status in ('pilot','available')
  and l.status in ('trialing','active','grace')
  and (l.starts_at is null or l.starts_at<=now())
  and (l.ends_at is null or l.ends_at>now() or (l.status='grace' and l.grace_ends_at>now()))
  and (l.grace_ends_at is null or l.grace_ends_at>now())
  and le.entitlement_key='branches.max';
 if v_branch_limit<=0 then raise exception 'an eligible license with branches.max is required' using errcode='42501'; end if;
 select count(*)::integer into v_used from commercial.tenant_branches
 where tenant_id=p_tenant_id and branch_status='active';
 if v_used>=v_branch_limit then raise exception 'branch quota reached' using errcode='22023'; end if;

 insert into public.organizations(name,account_type,description,city,phone,created_by,is_listed,is_verified)
 values(btrim(p_name),'restaurant','فرع تابع لعلامة تجارية على منصة معارف',
  nullif(btrim(coalesce(p_city,'')),''),nullif(btrim(coalesce(p_phone,'')),''),auth.uid(),false,false)
 returning id into v_branch_id;
 insert into public.memberships(organization_id,user_id,member_role)
 values(v_branch_id,auth.uid(),case when v_role='owner' then 'owner' else 'admin' end);
 insert into commercial.tenant_branches(tenant_id,brand_organization_id,branch_organization_id,created_by)
 values(p_tenant_id,p_brand_organization_id,v_branch_id,auth.uid());

 -- Start each branch with a copy of the brand menu; future edits remain branch-specific.
 insert into public.restaurant_menu_items(
  organization_id,name,description,category,price_egp,image_url,is_available,
  display_order,addons,price_options
 )
 select v_branch_id,name,description,category,price_egp,image_url,is_available,
  display_order,addons,price_options
 from public.restaurant_menu_items where organization_id=p_brand_organization_id;

 -- Copy weekly opening hours, but never copy pickup coordinates from another branch.
 insert into public.restaurant_operating_hours(
  restaurant_organization_id,weekday,opens_at,closes_at,is_closed,timezone
 )
 select v_branch_id,h.weekday,h.opens_at,h.closes_at,h.is_closed,h.timezone
 from public.restaurant_operating_hours h
 where h.restaurant_organization_id=p_brand_organization_id
  and not exists(select 1 from public.restaurant_operating_hours e
   where e.restaurant_organization_id=v_branch_id and e.weekday=h.weekday);

 insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
 values(auth.uid(),'tenant_restaurant_branch_created','tenant_branches',v_branch_id,
  jsonb_build_object('tenant_id',p_tenant_id,'brand_organization_id',p_brand_organization_id,
   'branch_organization_id',v_branch_id,'menu_copied',true,'pickup_location_copied',false));
 return v_branch_id;
end;
$$;

create or replace function public.commercial_tenant_branch_dashboard(
 p_tenant_id uuid,p_brand_organization_id uuid
) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare v_role text; v_limit integer; v_used integer; v_result jsonb;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select m.member_role into v_role
 from commercial.tenant_memberships m
 join commercial.business_tenants t on t.id=m.tenant_id
 where m.tenant_id=p_tenant_id and m.user_id=auth.uid()
  and m.membership_status='active' and t.status='active'
  and m.member_role in ('owner','admin')
 limit 1;
 if v_role is null
     or not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.manage_restaurants')
     or not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.manage_branches') then
  raise exception 'company branch management permission required' using errcode='42501';
 end if;
 if not exists(select 1 from commercial.tenant_organization_links x
  where x.tenant_id=p_tenant_id and x.organization_id=p_brand_organization_id
   and x.unit_type='restaurant' and x.status='active') then
  raise exception 'brand restaurant is not linked to this tenant' using errcode='42501';
 end if;
 select coalesce(max(case when jsonb_typeof(le.entitlement_value)='number'
  then (le.entitlement_value #>> '{}')::integer else 0 end),0)
 into v_limit
 from commercial.tenant_licenses l
 join commercial.products p on p.id=l.product_id
 join commercial.license_entitlements le on le.license_id=l.id
 where l.tenant_id=p_tenant_id and p.code in ('maaref_core','digital_menu')
  and p.lifecycle_status in ('pilot','available')
  and l.status in ('trialing','active','grace')
  and (l.starts_at is null or l.starts_at<=now())
  and (l.ends_at is null or l.ends_at>now() or (l.status='grace' and l.grace_ends_at>now()))
  and (l.grace_ends_at is null or l.grace_ends_at>now())
  and le.entitlement_key='branches.max';
 select count(*)::integer into v_used from commercial.tenant_branches
 where tenant_id=p_tenant_id and branch_status='active';
 select jsonb_build_object(
  'tenant_id',p_tenant_id,'brand_organization_id',p_brand_organization_id,
  'brand_name',o.name,'branch_limit',coalesce(v_limit,0),'branch_count',v_used,
  'can_create_branch',coalesce(v_limit,0)>v_used,
  'branches',coalesce((
   select jsonb_agg(jsonb_build_object(
    'branch_organization_id',b.branch_organization_id,'name',bo.name,
    'city',bo.city,'phone',bo.phone,'is_listed',bo.is_listed,
    'status',b.branch_status,
    'menu_item_count',(select count(*) from public.restaurant_menu_items mi where mi.organization_id=bo.id),
    'has_pickup_location',exists(select 1 from public.restaurant_pickup_locations pl where pl.restaurant_organization_id=bo.id),
    'weekly_hours_count',(select count(*) from public.restaurant_operating_hours h where h.restaurant_organization_id=bo.id)
   ) order by bo.name)
   from commercial.tenant_branches b
   join public.organizations bo on bo.id=b.branch_organization_id
   where b.tenant_id=p_tenant_id and b.brand_organization_id=p_brand_organization_id
  ),'[]'::jsonb)
 ) into v_result
 from public.organizations o where o.id=p_brand_organization_id;
 return v_result;
end;
$$;

create or replace function public.commercial_tenant_branch_dashboard(
 p_tenant_id uuid,p_brand_organization_id uuid
) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare v_role text; v_limit integer; v_used integer; v_result jsonb;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select m.member_role into v_role
 from commercial.tenant_memberships m
 join commercial.business_tenants t on t.id=m.tenant_id
 where m.tenant_id=p_tenant_id and m.user_id=auth.uid()
  and m.membership_status='active' and t.status='active'
  and m.member_role in ('owner','admin')
 limit 1;
 if v_role is null
     or not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.manage_restaurants')
     or not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.manage_branches') then
  raise exception 'company branch management permission required' using errcode='42501';
 end if;
 if not exists(select 1 from commercial.tenant_organization_links x
  where x.tenant_id=p_tenant_id and x.organization_id=p_brand_organization_id
   and x.unit_type='restaurant' and x.status='active') then
  raise exception 'brand restaurant is not linked to this tenant' using errcode='42501';
 end if;
 select coalesce(max(case when jsonb_typeof(le.entitlement_value)='number'
  then (le.entitlement_value #>> '{}')::integer else 0 end),0)
 into v_limit
 from commercial.tenant_licenses l
 join commercial.products p on p.id=l.product_id
 join commercial.license_entitlements le on le.license_id=l.id
 where l.tenant_id=p_tenant_id and p.code in ('maaref_core','digital_menu')
  and p.lifecycle_status in ('pilot','available')
  and l.status in ('trialing','active','grace')
  and (l.starts_at is null or l.starts_at<=now())
  and (l.ends_at is null or l.ends_at>now() or (l.status='grace' and l.grace_ends_at>now()))
  and (l.grace_ends_at is null or l.grace_ends_at>now())
  and le.entitlement_key='branches.max';
 select count(*)::integer into v_used from commercial.tenant_branches
 where tenant_id=p_tenant_id and branch_status='active';
 select jsonb_build_object(
  'tenant_id',p_tenant_id,'brand_organization_id',p_brand_organization_id,
  'brand_name',o.name,'branch_limit',coalesce(v_limit,0),'branch_count',v_used,
  'can_create_branch',coalesce(v_limit,0)>v_used,
  'branches',coalesce((
   select jsonb_agg(jsonb_build_object(
    'branch_organization_id',b.branch_organization_id,'name',bo.name,
    'city',bo.city,'phone',bo.phone,'is_listed',bo.is_listed,
    'status',b.branch_status,
    'menu_item_count',(select count(*) from public.restaurant_menu_items mi where mi.organization_id=bo.id),
    'has_pickup_location',exists(select 1 from public.restaurant_pickup_locations pl where pl.restaurant_organization_id=bo.id),
    'weekly_hours_count',(select count(*) from public.restaurant_operating_hours h where h.restaurant_organization_id=bo.id)
   ) order by bo.name)
   from commercial.tenant_branches b
   join public.organizations bo on bo.id=b.branch_organization_id
   where b.tenant_id=p_tenant_id and b.brand_organization_id=p_brand_organization_id
  ),'[]'::jsonb)
 ) into v_result
 from public.organizations o where o.id=p_brand_organization_id;
 return v_result;
end;
$$;

revoke all on function public.commercial_tenant_create_branch(uuid,uuid,text,text,text) from public,anon,authenticated;

revoke all on function public.commercial_tenant_create_branch(uuid,uuid,text,text,text) from public,anon,authenticated;
revoke all on function public.commercial_tenant_branch_dashboard(uuid,uuid) from public,anon,authenticated;
grant execute on function public.commercial_tenant_create_branch(uuid,uuid,text,text,text) to authenticated;
grant execute on function public.commercial_tenant_branch_dashboard(uuid,uuid) to authenticated;

commit;
