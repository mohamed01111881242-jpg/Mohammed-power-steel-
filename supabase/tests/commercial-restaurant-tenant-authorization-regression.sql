-- Regression gate for commercial restaurant menu/order authorization.
-- This test is intentionally expected to FAIL against the currently inspected live
-- catalog until the narrowly scoped tenant-link authorization fix is implemented.
-- Run only against a disposable PostgreSQL database reconstructed from the
-- authoritative schema/migration ledger. Never run as a production migration.
do $$
declare
  v_menu_insert text;
  v_menu_update text;
  v_order_insert text;
  v_handoff text;
  v_delivery text;
  v_storefront text;
begin
  select coalesce(pg_get_expr(pol.with_check, pol.polrelid), '')
    into v_menu_insert
  from pg_policy pol
  where pol.polname = 'restaurant_menu_manager_insert'
    and pol.polrelid = 'public.restaurant_menu_items'::regclass;
  select coalesce(pg_get_expr(pol.with_check, pol.polrelid), '')
    into v_menu_update
  from pg_policy pol
  where pol.polname = 'restaurant_menu_manager_update'
    and pol.polrelid = 'public.restaurant_menu_items'::regclass;
  select coalesce(pg_get_expr(pol.with_check, pol.polrelid), '')
    into v_order_insert
  from pg_policy pol
  where pol.polname = 'restaurant_order_items_customer_insert'
    and pol.polrelid = 'public.restaurant_order_items'::regclass;

  if v_menu_insert is null or v_menu_update is null or v_order_insert is null then
    raise exception 'required restaurant menu/order RLS policies are missing';
  end if;

  if v_menu_insert not like '%tenant_organization_links%'
     or v_menu_insert not like '%tenant.manage_restaurants%'
     or v_menu_insert not like '%unit_type%'
     or v_menu_insert not like '%active%'
     or v_menu_update not like '%tenant_organization_links%'
     or v_menu_update not like '%tenant.manage_restaurants%'
     or v_order_insert not like '%tenant_organization_links%'
     or v_order_insert not like '%tenant.manage_restaurants%'
     or v_order_insert not like '%targeted_provider_organization_id%' then
    raise exception 'commercial menu/order writes must require the active restaurant tenant link, delegated capability, and exact request target';
  end if;

  select pg_get_functiondef(
    'public.save_food_order_handoff(uuid,uuid,text,text,text,double precision,double precision,text)'::regprocedure
  ) into v_handoff;
  if v_handoff not like '%tenant_organization_links%'
     or v_handoff not like '%tenant.manage_restaurants%'
     or v_handoff not like '%targeted_provider_organization_id%'
     or v_handoff not like '%Customer access required%' then
    raise exception 'handoff must preserve customer ownership and require active commercial restaurant authorization';
  end if;

  select pg_get_functiondef(p.oid) into v_delivery
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'private'
    and p.proname = 'create_restaurant_food_order_delivery_request'
  order by p.oid desc limit 1;
  if v_delivery is null
     or v_delivery not like '%tenant_organization_links%'
     or v_delivery not like '%tenant.manage_restaurants%' then
    raise exception 'ready-order delivery dispatch must require active commercial restaurant authorization';
  end if;

  select pg_get_functiondef(
    'public.commercial_public_tenant_storefront(text,text)'::regprocedure
  ) into v_storefront;
  if v_storefront not like '%brand_organization_id%'
     or v_storefront not like '%tenant_organization_links%'
     or v_storefront not like '%unit_type%'
     or v_storefront not like '%status%' then
    raise exception 'public branch visibility must re-check the active parent restaurant link';
  end if;
end;
$$;
