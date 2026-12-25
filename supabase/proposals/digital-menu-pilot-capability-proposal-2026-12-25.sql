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
    'tenant.restaurant_checkout_pilot'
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
