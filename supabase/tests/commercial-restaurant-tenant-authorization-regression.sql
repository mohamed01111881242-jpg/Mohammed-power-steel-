-- Regression gate for commercial restaurant menu/order authorization.
-- Structural only: run against a disposable PostgreSQL database reconstructed from
-- the authoritative schema/migration ledger. Never run against production.
-- This test is expected to fail until the commercial tenant authorization fix lands.
do $$
declare
  v_menu_using text;
  v_menu_check text;
  v_order_insert text;
  v_handoff text;
  v_delivery text;
  v_storefront text;
begin
  -- The live catalog has one combined manager policy (not separate insert/update
  -- policies). Check both sides of that exact policy without assuming its command
  -- has been split into multiple policies.
  select coalesce(pg_get_expr(pol.qual, pol.polrelid), ''),
         coalesce(pg_get_expr(pol.with_check, pol.polrelid), '')
    into v_menu_using, v_menu_check
  from pg_policy pol
  where pol.polname = 'Restaurant managers manage menu'
    and pol.polrelid = 'public.restaurant_menu_items'::regclass
    and pol.polcmd = '*';

  select coalesce(pg_get_expr(pol.with_check, pol.polrelid), '')
    into v_order_insert
  from pg_policy pol
  where pol.polname = 'restaurant_order_items_customer_insert'
    and pol.polrelid = 'public.restaurant_order_items'::regclass
    and pol.polcmd = 'a';

  if v_menu_using is null or v_menu_check is null or v_order_insert is null then
    raise exception 'required restaurant menu/order RLS policies are missing or have changed shape';
  end if;

  if v_menu_using not like '%tenant_organization_links%'
     or v_menu_using not like '%tenant.manage_restaurants%'
     or v_menu_using not like '%unit_type%'
     or v_menu_using not like '%active%'
     or v_menu_check not like '%tenant_organization_links%'
     or v_menu_check not like '%tenant.manage_restaurants%'
     or v_menu_check not like '%unit_type%'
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
