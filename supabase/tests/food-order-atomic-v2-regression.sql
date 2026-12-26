-- Disposable PostgreSQL regression checks for create_food_order_atomic_v2.
\set ON_ERROR_STOP on
SET ROLE authenticated;
DO $$
DECLARE
  v_actor uuid := '90000000-0000-4000-8000-000000000001';
  v_key uuid := '50000000-0000-4000-8000-000000000001';
  v_request uuid;
  v_retry uuid;
  v_reseller_request uuid;
  v_standalone_request uuid;
  v_count integer;
  v_failed boolean;
  v_total numeric;
  v_before_requests integer;
  v_before_items integer;
  v_before_handoff integer;
  v_before_notifications integer;
  v_before_jobs integer;
  v_before_timeline integer;
  -- Deliberately include forged client prices; the RPC must ignore them and price from catalog.
  v_payload jsonb := '[{"menu_item_id":"40000000-0000-4000-8000-000000000001","quantity":2,"variant_name":"Regular","price":0,"unit_price_egp":0,"line_total":0,"addons":["Tahina","Pickle"]}]'::jsonb;
BEGIN
  IF current_user<>'authenticated' THEN
    RAISE EXCEPTION 'regression must execute as authenticated, not postgres';
  END IF;
  PERFORM set_config('request.jwt.claim.sub',v_actor::text,false);

  -- A listed restaurant with no tenant/license/entitlement mapping must fail closed.
  v_failed:=false;
  BEGIN
    PERFORM public.create_food_order_atomic_v2(
      '50000000-0000-4000-8000-000000000099',
      '10000000-0000-4000-8000-000000000001',
      '20000000-0000-4000-8000-000000000002',
      'Fixture Customer','01012345678','12 Test Street, Building 4',30.1,31.2,'Cairo',
      v_payload,'unlicensed restaurant test'
    );
  EXCEPTION WHEN SQLSTATE '42501' THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'commercially mapped restaurant without license was accepted'; END IF;

  -- Restore the licensed-tenant cart for the remaining direct/reseller pricing tests.
  v_payload := '[{"menu_item_id":"40000000-0000-4000-8000-000000000001","quantity":2,"variant_name":"Regular","price":0,"unit_price_egp":0,"line_total":0,"addons":["Tahina","Pickle"]}]'::jsonb;



  -- Restore the licensed-tenant payload for the direct/reseller pricing and idempotency cases.
  v_payload := '[{"menu_item_id":"40000000-0000-4000-8000-000000000001","quantity":2,"variant_name":"Regular","price":0,"unit_price_egp":0,"line_total":0,"addons":["Tahina","Pickle"]}]'::jsonb;

  -- A valid license and restaurants.max do not grant checkout without the dedicated pilot permission.
  v_failed:=false;
  BEGIN
    PERFORM public.create_food_order_atomic_v2(
      '50000000-0000-4000-8000-000000000106',
      '10000000-0000-4000-8000-000000000001',
      '20000000-0000-4000-8000-000000000006',
      'Fixture Customer','01012345678','12 Test Street, Building 4',30.1,31.2,'Cairo',
      v_payload,'missing pilot permission test'
    );
  EXCEPTION WHEN SQLSTATE '42501' THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'valid restaurant license without pilot permission was accepted'; END IF;

  -- An otherwise fully mapped tenant with an expired license must fail closed.
  v_failed:=false;
  BEGIN
    PERFORM public.create_food_order_atomic_v2(
      '50000000-0000-4000-8000-000000000101',
      '10000000-0000-4000-8000-000000000001',
      '20000000-0000-4000-8000-000000000004',
      'Fixture Customer','01012345678','12 Test Street, Building 4',30.1,31.2,'Cairo',
      v_payload,'expired license test'
    );
  EXCEPTION WHEN SQLSTATE '42501' THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'restaurant with expired license was accepted'; END IF;

  -- A valid-looking license cannot bypass a product that is still in development.
  v_failed:=false;
  BEGIN
    PERFORM public.create_food_order_atomic_v2(
      '50000000-0000-4000-8000-000000000102',
      '10000000-0000-4000-8000-000000000001',
      '20000000-0000-4000-8000-000000000005',
      'Fixture Customer','01012345678','12 Test Street, Building 4',30.1,31.2,'Cairo',
      v_payload,'development product test'
    );
  EXCEPTION WHEN SQLSTATE '42501' THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'restaurant product still in development was accepted'; END IF;

  v_request := public.create_food_order_atomic_v2(
    v_key,
    '10000000-0000-4000-8000-000000000001',
    '20000000-0000-4000-8000-000000000001',
    'Fixture Customer','01012345678','12 Test Street, Building 4',30.1,31.2,'Cairo',
    v_payload,'fixture note'
  );
  v_retry := public.create_food_order_atomic_v2(
    v_key,
    '10000000-0000-4000-8000-000000000001',
    '20000000-0000-4000-8000-000000000001',
    'Fixture Customer','01012345678','12 Test Street, Building 4',30.1,31.2,'Cairo',
    v_payload,'fixture note'
  );
  IF v_request IS DISTINCT FROM v_retry THEN
    RAISE EXCEPTION 'same-key retry returned a different request ID';
  END IF;

  -- Production AFTER INSERT triggers must atomically create restaurant notifications and timeline.
  IF (SELECT count(*) FROM public.maaref_notifications)<>3
     OR (SELECT count(*) FROM public.maaref_notification_jobs)<>6
     OR (SELECT count(*) FROM public.maaref_notifications WHERE event_key='request:'||v_request::text)<>1
     OR (SELECT count(*) FROM public.maaref_notifications WHERE event_key='restaurant-food-order:'||v_request::text)<>2
     OR (SELECT count(*) FROM public.service_request_timeline WHERE request_id=v_request AND event_type='request_created')<>1 THEN
    RAISE EXCEPTION 'production notification/timeline trigger side effects mismatch: notifications %, jobs %, generic matches %, targeted alerts %, timeline %',
      (SELECT count(*) FROM public.maaref_notifications),
      (SELECT count(*) FROM public.maaref_notification_jobs),
      (SELECT count(*) FROM public.maaref_notifications WHERE event_key='request:'||v_request::text),
      (SELECT count(*) FROM public.maaref_notifications WHERE event_key='restaurant-food-order:'||v_request::text),
      (SELECT count(*) FROM public.service_request_timeline WHERE request_id=v_request AND event_type='request_created');
  END IF;

  -- The production BEFORE INSERT subscription-limit trigger must still enforce the free-plan quota.
  UPDATE public.subscription_plans
  SET features=jsonb_set(features,'{monthly_requests}','1'::jsonb)
  WHERE code='free';
  v_failed:=false;
  BEGIN
    PERFORM public.create_food_order_atomic_v2(
      '50000000-0000-4000-8000-000000000096',
      '10000000-0000-4000-8000-000000000001',
      '20000000-0000-4000-8000-000000000001',
      'Fixture Customer','01012345678','12 Test Street, Building 4',30.1,31.2,'Cairo',
      v_payload,'quota limit test'
    );
  EXCEPTION WHEN SQLSTATE 'P0001' THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'production monthly request quota trigger was bypassed'; END IF;
  UPDATE public.subscription_plans
  SET features=jsonb_set(features,'{monthly_requests}','1000'::jsonb)
  WHERE code='free';

  -- A successful order remains retrievable after the platform pauses new orders.
  PERFORM set_config('maaref.delivery_orders_enabled','false',false);
  v_retry := public.create_food_order_atomic_v2(
    v_key,
    '10000000-0000-4000-8000-000000000001',
    '20000000-0000-4000-8000-000000000001',
    'Fixture Customer','01012345678','12 Test Street, Building 4',30.1,31.2,'Cairo',
    v_payload,'fixture note'
  );
  IF v_request IS DISTINCT FROM v_retry THEN
    RAISE EXCEPTION 'successful retry failed after ordering was paused';
  END IF;

  v_failed:=false;
  BEGIN
    PERFORM public.create_food_order_atomic_v2(
      '50000000-0000-4000-8000-000000000098',
      '10000000-0000-4000-8000-000000000001',
      '20000000-0000-4000-8000-000000000001',
      'Fixture Customer','01012345678','12 Test Street, Building 4',30.1,31.2,'Cairo',
      v_payload,'new order while paused'
    );
  EXCEPTION WHEN SQLSTATE '55000' THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'new order was accepted while ordering feature was paused'; END IF;
  PERFORM set_config('maaref.delivery_orders_enabled','true',false);

  -- Snapshot committed rows, then inject a failure on the final handoff write.
  SELECT count(*) INTO v_before_requests FROM public.service_requests WHERE request_type='food_order';
  SELECT count(*) INTO v_before_items FROM public.restaurant_order_items;
  SELECT private.fixture_handoff_count() INTO v_before_handoff;
  SELECT count(*) INTO v_before_notifications FROM public.maaref_notifications;
  SELECT count(*) INTO v_before_jobs FROM public.maaref_notification_jobs;
  SELECT count(*) INTO v_before_timeline FROM public.service_request_timeline;
  PERFORM set_config('maaref.fail_handoff_insert','true',false);
  v_failed:=false;
  BEGIN
    PERFORM public.create_food_order_atomic_v2(
      '50000000-0000-4000-8000-000000000097',
      '10000000-0000-4000-8000-000000000001',
      '20000000-0000-4000-8000-000000000001',
      'Fixture Customer','01012345678','12 Test Street, Building 4',30.1,31.2,'Cairo',
      v_payload,'injected late failure'
    );
  EXCEPTION WHEN SQLSTATE '55000' THEN v_failed:=true;
  END;
  PERFORM set_config('maaref.fail_handoff_insert','false',false);
  IF NOT v_failed THEN RAISE EXCEPTION 'late handoff failure injection did not fire'; END IF;
  IF (SELECT count(*) FROM public.service_requests WHERE request_type='food_order')<>v_before_requests
     OR (SELECT count(*) FROM public.restaurant_order_items)<>v_before_items
     OR private.fixture_handoff_count()<>v_before_handoff
     OR (SELECT count(*) FROM public.maaref_notifications)<>v_before_notifications
     OR (SELECT count(*) FROM public.maaref_notification_jobs)<>v_before_jobs
     OR (SELECT count(*) FROM public.service_request_timeline)<>v_before_timeline THEN
    RAISE EXCEPTION 'late handoff failure left partial rows: requests %/% items %/% handoff %/% notifications %/% jobs %/% timeline %/%',
      (SELECT count(*) FROM public.service_requests WHERE request_type='food_order'),v_before_requests,
      (SELECT count(*) FROM public.restaurant_order_items),v_before_items,
      private.fixture_handoff_count(),v_before_handoff,
      (SELECT count(*) FROM public.maaref_notifications),v_before_notifications,
      (SELECT count(*) FROM public.maaref_notification_jobs),v_before_jobs,
      (SELECT count(*) FROM public.service_request_timeline),v_before_timeline;
  END IF;

  SELECT count(*) INTO v_count FROM public.service_requests WHERE id=v_request AND request_type='food_order';
  IF v_count<>1 THEN RAISE EXCEPTION 'expected one parent food order, got %',v_count; END IF;
  SELECT count(*),sum(line_total_egp) INTO v_count,v_total
    FROM public.restaurant_order_items WHERE request_id=v_request;
  IF v_count<>1 OR v_total<>116 THEN
    RAISE EXCEPTION 'server catalog calculation mismatch: item_count %, total %',v_count,v_total;
  END IF;
  IF NOT EXISTS(
    SELECT 1 FROM public.restaurant_order_items
    WHERE request_id=v_request AND unit_price_egp=50 AND extras_total_egp=8
      AND addons='[{"name":"Tahina","price":5},{"name":"Pickle","price":3}]'::jsonb
  ) THEN RAISE EXCEPTION 'authoritative variant/add-on snapshot was not stored'; END IF;
  IF NOT private.fixture_handoff_matches(v_request,'Cairo',30.1,31.2) THEN
    RAISE EXCEPTION 'handoff details were not committed';
  END IF;
  IF EXISTS(SELECT 1 FROM public.service_requests WHERE parent_request_id=v_request AND request_type='delivery') THEN
    RAISE EXCEPTION 'delivery child must not be created before restaurant-ready';
  END IF;

  v_failed:=false;
  BEGIN
    PERFORM public.create_food_order_atomic_v2(
      v_key,'10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001',
      'Fixture Customer','01012345678','12 Test Street, Building 4',30.1,31.2,'Cairo',
      '[{"menu_item_id":"40000000-0000-4000-8000-000000000001","quantity":3,"variant_name":"Regular","addons":["Tahina","Pickle"]}]'::jsonb,
      'fixture note'
    );
  EXCEPTION WHEN SQLSTATE '22023' THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'same key with different payload was not rejected'; END IF;

  v_failed:=false;
  BEGIN
    PERFORM public.create_food_order_atomic_v2(
      '50000000-0000-4000-8000-000000000002',
      '30000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001',
      'Fixture Customer','01012345678','12 Test Street, Building 4',30.1,31.2,'Cairo',
      v_payload,null
    );
  EXCEPTION WHEN SQLSTATE '42501' THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'cross-tenant customer organization was accepted'; END IF;

  v_failed:=false;
  BEGIN
    PERFORM public.create_food_order_atomic_v2(
      '50000000-0000-4000-8000-000000000003',
      '10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001',
      'Fixture Customer','01012345678','12 Test Street, Building 4',30.1,31.2,'Cairo',
      '[{"menu_item_id":"40000000-0000-4000-8000-000000000001","quantity":1,"variant_name":"Regular","addons":["Free Extra"]}]'::jsonb,
      null
    );
  EXCEPTION WHEN SQLSTATE '22023' THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'forged add-on was accepted'; END IF;

  v_failed:=false;
  BEGIN
    PERFORM public.create_food_order_atomic_v2(
      '50000000-0000-4000-8000-000000000004',
      '10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001',
      'Fixture Customer','01012345678','12 Test Street, Building 4',30.1,31.2,'Cairo',
      '[{"menu_item_id":"40000000-0000-4000-8000-000000000002","quantity":1,"variant_name":"السعر الأساسي","addons":[]}]'::jsonb,
      null
    );
  EXCEPTION WHEN SQLSTATE '22023' THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'unavailable menu item was accepted'; END IF;

  SELECT count(*) INTO v_count FROM public.service_requests WHERE request_type='food_order';
  IF v_count<>1 THEN RAISE EXCEPTION 'failed transactions left partial parent orders: %',v_count; END IF;
  SELECT count(*) INTO v_count FROM public.restaurant_order_items;
  IF v_count<>1 THEN RAISE EXCEPTION 'failed transactions left partial order items: %',v_count; END IF;
  SELECT private.fixture_handoff_count() INTO v_count;
  IF v_count<>1 THEN RAISE EXCEPTION 'failed transactions left partial handoff rows: %',v_count; END IF;

  -- A reseller tenant is accepted only with an active reseller, matching license,
  -- active product grant, active branch, and positive restaurants.max entitlement.
  v_payload := '[{"menu_item_id":"40000000-0000-4000-8000-000000000003","quantity":1,"variant_name":"السعر الأساسي","addons":[]}]'::jsonb;
  v_reseller_request := public.create_food_order_atomic_v2(
    '50000000-0000-4000-8000-000000000100',
    '10000000-0000-4000-8000-000000000001',
    '20000000-0000-4000-8000-000000000003',
    'Fixture Customer','01012345678','12 Reseller Street, Building 4',30.1,31.2,'Cairo',
    v_payload,'reseller tenant entitlement test'
  );
  IF v_reseller_request IS NULL
     OR NOT private.fixture_handoff_matches(v_reseller_request,'Cairo',30.1,31.2) THEN
    RAISE EXCEPTION 'valid reseller tenant checkout did not commit parent and handoff';
  END IF;

  IF has_function_privilege('anon','public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text)','EXECUTE') THEN
    RAISE EXCEPTION 'anon unexpectedly has atomic checkout EXECUTE';
  END IF;
  IF NOT has_function_privilege('authenticated','public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text)','EXECUTE') THEN
    RAISE EXCEPTION 'authenticated is missing atomic checkout EXECUTE';
  END IF;
  RAISE NOTICE 'atomic order, authoritative pricing, handoff, retry, mismatch, tenant isolation, forged add-on, unavailable item, production quota/notification/timeline triggers, rollback of trigger side effects, no-early-delivery and ACL checks passed';
END $$;
RESET ROLE;

-- Add restaurant actors only after the food-order notification baseline assertions.
insert into public.memberships(organization_id,user_id,member_role) values
('20000000-0000-4000-8000-000000000001','90000000-0000-4000-8000-000000000002','owner'),
('20000000-0000-4000-8000-000000000003','90000000-0000-4000-8000-000000000002','owner'),
('20000000-0000-4000-8000-000000000004','90000000-0000-4000-8000-000000000002','owner'),
('20000000-0000-4000-8000-000000000005','90000000-0000-4000-8000-000000000002','owner'),
('20000000-0000-4000-8000-000000000006','90000000-0000-4000-8000-000000000002','owner'),
('20000000-0000-4000-8000-000000000007','90000000-0000-4000-8000-000000000002','owner'),
('20000000-0000-4000-8000-000000000008','90000000-0000-4000-8000-000000000002','owner'),
('20000000-0000-4000-8000-000000000009','90000000-0000-4000-8000-000000000002','owner'),
('20000000-0000-4000-8000-000000000001','90000000-0000-4000-8000-000000000003','staff');

-- Digital-menu catalog editing is separately entitled from restaurant checkout.
select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000002',false);
set role authenticated;
select private.restaurant_tenant_menu_is_entitled('20000000-0000-4000-8000-000000000001') as menu_entitled,
       private.commercial_scope_access_allowed('tenant','a1000000-0000-4000-8000-000000000001','tenant.digital_menu_pilot') as catalog_capability,
       exists(select 1 from public.memberships where organization_id='20000000-0000-4000-8000-000000000001' and user_id=auth.uid() and member_role in ('owner','admin','manager')) as org_manager_membership;
do $menu_status$
begin
if (public.restaurant_menu_management_status('20000000-0000-4000-8000-000000000001')->>'can_manage_menu')::boolean is distinct from true then
  raise exception 'authorized tenant owner menu preflight did not return true';
end if;
if (public.restaurant_menu_management_status('20000000-0000-4000-8000-000000000009')->>'can_manage_menu')::boolean is distinct from false then
  raise exception 'missing catalog capability menu preflight did not return false';
end if;
end
$menu_status$;
do $menu_entitlement$
declare
  v_rows integer;
begin
  update public.restaurant_menu_items set price_egp=41
  where id='40000000-0000-4000-8000-000000000001';
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'valid direct tenant menu owner could not edit catalog'; end if;

  insert into public.restaurant_menu_items(id,organization_id,name,price_egp,is_available,addons,price_options)
  values('40000000-0000-4000-8000-000000000010','20000000-0000-4000-8000-000000000001','Authorized inserted item',19,false,'[]','[]');
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'licensed tenant menu owner could not insert a catalog item'; end if;

  update public.restaurant_menu_items set price_egp=36
  where id='40000000-0000-4000-8000-000000000003';
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'valid reseller/grace tenant menu owner could not edit catalog'; end if;

  update public.restaurant_menu_items set price_egp=26
  where id='40000000-0000-4000-8000-000000000006';
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'catalog permission must remain independent from checkout permission'; end if;

  update public.restaurant_menu_items set price_egp=26
  where id='40000000-0000-4000-8000-000000000007';
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'standalone marketplace restaurant behavior was not preserved'; end if;

  update public.restaurant_menu_items set price_egp=26
  where id='40000000-0000-4000-8000-000000000008';
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'licensed tenant branch could not edit its branch catalog'; end if;

  update public.restaurant_menu_items set price_egp=26
  where id='40000000-0000-4000-8000-000000000004';
  get diagnostics v_rows=row_count;
  if v_rows<>0 then raise exception 'expired tenant license unexpectedly allowed catalog editing'; end if;

  update public.restaurant_menu_items set price_egp=26
  where id='40000000-0000-4000-8000-000000000005';
  get diagnostics v_rows=row_count;
  if v_rows<>0 then raise exception 'development-only product unexpectedly allowed catalog editing'; end if;

  update public.restaurant_menu_items set price_egp=26
  where id='40000000-0000-4000-8000-000000000009';
  get diagnostics v_rows=row_count;
  if v_rows<>0 then raise exception 'tenant without dedicated digital-menu capability unexpectedly edited catalog'; end if;

  v_rows:=0;
  begin
    insert into public.restaurant_menu_items(id,organization_id,name,price_egp,is_available,addons,price_options)
    values('40000000-0000-4000-8000-000000000011','20000000-0000-4000-8000-000000000009','Unauthorized inserted item',19,false,'[]','[]');
  exception when insufficient_privilege then
    v_rows:=1;
  end;
  if v_rows<>1 then raise exception 'tenant without digital-menu capability unexpectedly inserted a catalog item'; end if;

  delete from public.restaurant_menu_items where id='40000000-0000-4000-8000-000000000002';
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'licensed tenant menu owner could not delete an unavailable catalog item'; end if;

  if has_table_privilege('anon','public.restaurant_menu_items','UPDATE') then
    raise exception 'anon unexpectedly has direct menu update privilege';
  end if;
  if not has_function_privilege('authenticated','private.restaurant_tenant_menu_is_entitled(uuid)','EXECUTE') then
    raise exception 'authenticated is missing the RLS entitlement helper execute grant';
  end if;
  if has_function_privilege('anon','private.restaurant_tenant_menu_is_entitled(uuid)','EXECUTE') then
    raise exception 'anon unexpectedly has menu entitlement helper execution';
  end if;
  if not has_function_privilege('authenticated','public.restaurant_menu_management_status(uuid)','EXECUTE') then
    raise exception 'authenticated is missing menu management status RPC';
  end if;
  if has_function_privilege('anon','public.restaurant_menu_management_status(uuid)','EXECUTE') then
    raise exception 'anon unexpectedly has menu management status RPC';
  end if;
end
$menu_entitlement$;
reset role;

-- Manager/admin role matrix: authorized within the assigned restaurant, denied across tenants.
select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000005',false);
set role authenticated;
do $menu_manager_scope$
declare v_rows integer; v_status jsonb; v_denied boolean:=false;
begin
  update public.restaurant_menu_items set price_egp=44
  where id='40000000-0000-4000-8000-000000000006';
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'scoped restaurant manager could not edit licensed catalog'; end if;
  v_status:=public.restaurant_menu_management_status('20000000-0000-4000-8000-000000000006');
  if (v_status->>'can_manage_menu')::boolean is distinct from true then
    raise exception 'scoped manager preflight did not confirm licensed catalog access';
  end if;
  update public.restaurant_menu_items set price_egp=37
  where id='40000000-0000-4000-8000-000000000003';
  get diagnostics v_rows=row_count;
  if v_rows<>0 then raise exception 'manager edited a different tenant restaurant'; end if;
  if private.restaurant_tenant_menu_is_entitled('20000000-0000-4000-8000-000000000003') then
    raise exception 'manager entitlement helper leaked another tenant entitlement';
  end if;
  begin
    perform public.commercial_tenant_restaurant_branches_readonly(
      'a1000000-0000-4000-8000-000000000001',
      '20000000-0000-4000-8000-000000000001'
    );
  exception when sqlstate '42501' then
    v_denied:=true;
  end;
  if not v_denied then raise exception 'restaurant manager unexpectedly received tenant owner branch inventory'; end if;
end
$menu_manager_scope$;
reset role;

select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000006',false);
set role authenticated;
do $menu_admin_scope$
declare v_rows integer; v_status jsonb;
begin
  update public.restaurant_menu_items set price_egp=38
  where id='40000000-0000-4000-8000-000000000003';
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'scoped restaurant admin could not edit licensed catalog'; end if;
  v_status:=public.restaurant_menu_management_status('20000000-0000-4000-8000-000000000003');
  if (v_status->>'can_manage_menu')::boolean is distinct from true then
    raise exception 'scoped admin preflight did not confirm licensed catalog access';
  end if;
  update public.restaurant_menu_items set price_egp=45
  where id='40000000-0000-4000-8000-000000000001';
  get diagnostics v_rows=row_count;
  if v_rows<>0 then raise exception 'restaurant admin edited a different tenant restaurant'; end if;
end
$menu_admin_scope$;
reset role;

select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000003',false);
set role authenticated;
do $menu_staff$
declare v_rows integer;
begin
  update public.restaurant_menu_items set price_egp=42
  where id='40000000-0000-4000-8000-000000000001';
  get diagnostics v_rows=row_count;
  if v_rows<>0 then raise exception 'restaurant staff unexpectedly received catalog editing rights'; end if;
  begin
    perform public.restaurant_menu_management_status('20000000-0000-4000-8000-000000000001');
    raise exception 'restaurant staff unexpectedly passed menu management preflight';
  exception when sqlstate '42501' then
    null;
  end;
end
$menu_staff$;
reset role;

select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000004',false);
set role authenticated;
do $menu_nonmember$
declare v_rows integer;
begin
  update public.restaurant_menu_items set price_egp=43
  where id='40000000-0000-4000-8000-000000000001';
  get diagnostics v_rows=row_count;
  if v_rows<>0 then raise exception 'non-member unexpectedly received catalog editing rights'; end if;
  if private.restaurant_tenant_menu_is_entitled('20000000-0000-4000-8000-000000000001') then
    raise exception 'non-member entitlement helper exposed another restaurant license';
  end if;
  begin
    perform public.restaurant_menu_management_status('20000000-0000-4000-8000-000000000001');
    raise exception 'non-member unexpectedly passed menu management preflight';
  exception when sqlstate '42501' then
    null;
  end;
end
$menu_nonmember$;
reset role;

-- Public tenant storefront honors the catalog permission but does not require checkout permission.
set role anon;
do $public_menu_storefront$
declare v_storefront jsonb;
begin
  v_storefront:=public.commercial_public_tenant_storefront('fixture-menu',null);
  if v_storefront is null or v_storefront->>'brand_name'<>'Fixture Digital Menu'
     or jsonb_array_length(v_storefront->'restaurants')<>1 then
    raise exception 'licensed digital-menu tenant storefront did not return its listed brand menu';
  end if;

  v_storefront:=public.commercial_public_tenant_storefront('reseller-menu',null);
  if v_storefront is null then
    raise exception 'valid reseller grace tenant storefront was not available';
  end if;

  v_storefront:=public.commercial_public_tenant_storefront(null,'verified.fixture.test');
  if v_storefront is null then
    raise exception 'verified custom domain did not resolve its licensed digital-menu storefront';
  end if;

  v_storefront:=public.commercial_public_tenant_storefront('menu-only',null);
  if v_storefront is null then
    raise exception 'digital menu storefront must not require checkout permission';
  end if;

  v_storefront:=public.commercial_public_tenant_storefront('no-menu-capability',null);
  if v_storefront is not null then
    raise exception 'tenant without digital-menu capability unexpectedly published a storefront';
  end if;

  v_storefront:=public.commercial_public_tenant_storefront('expired-menu',null);
  if v_storefront is not null then
    raise exception 'expired license unexpectedly published a storefront';
  end if;

  v_storefront:=public.commercial_public_tenant_storefront('development-menu',null);
  if v_storefront is not null then
    raise exception 'development-only product unexpectedly published a storefront';
  end if;

  v_storefront:=public.commercial_public_tenant_storefront(null,'pending.fixture.test');
  if v_storefront is not null then
    raise exception 'unverified custom domain unexpectedly published a storefront';
  end if;

  if not has_function_privilege('anon','public.commercial_public_tenant_storefront(text,text)','EXECUTE') then
    raise exception 'anon lost public storefront execute permission';
  end if;
end
$public_menu_storefront$;
reset role;

-- Publishing requires profile and digital-menu capabilities; unpublishing remains available to the owner.
select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000002',false);
set role authenticated;
do $tenant_publication$
declare v_result jsonb; v_denied boolean:=false;
begin
  v_result:=public.commercial_tenant_set_publication(
    'a1000000-0000-4000-8000-000000000001',true
  );
  if (v_result->>'public_enabled')::boolean is distinct from true then
    raise exception 'authorized digital-menu tenant could not publish storefront';
  end if;

  begin
    perform public.commercial_tenant_set_publication(
      'a1000000-0000-4000-8000-000000000007',true
    );
  exception when sqlstate '42501' then
    v_denied:=true;
  end;
  if not v_denied then
    raise exception 'tenant without digital-menu capability unexpectedly published storefront';
  end if;

  v_result:=public.commercial_tenant_set_publication(
    'a1000000-0000-4000-8000-000000000007',false
  );
  if (v_result->>'public_enabled')::boolean is distinct from false then
    raise exception 'owner could not unpublish storefront after capability was revoked';
  end if;

  if not has_function_privilege('authenticated','public.commercial_tenant_set_publication(uuid,boolean)','EXECUTE') then
    raise exception 'authenticated owner missing publication RPC execute';
  end if;
  if has_function_privilege('anon','public.commercial_tenant_set_publication(uuid,boolean)','EXECUTE') then
    raise exception 'anon unexpectedly has tenant publication RPC execute';
  end if;
end
$tenant_publication$;
reset role;

-- Tenant owners can see their linked branch inventory without receiving branch-creation rights.
select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000002',false);
set role authenticated;
do $branch_inventory$
declare v_result jsonb; v_denied boolean:=false;
begin
  v_result:=public.commercial_tenant_restaurant_branches_readonly(
    'a1000000-0000-4000-8000-000000000001',
    '20000000-0000-4000-8000-000000000001'
  );
  if jsonb_array_length(v_result->'branches')<2 then
    raise exception 'tenant owner did not receive linked brand and branch inventory';
  end if;
  if not exists(
    select 1 from jsonb_array_elements(v_result->'branches') b
    where b->>'branch_organization_id'='20000000-0000-4000-8000-000000000008'
  ) then
    raise exception 'tenant branch inventory omitted the linked branch organization';
  end if;

  begin
    perform public.commercial_tenant_restaurant_branches_readonly(
      'a1000000-0000-4000-8000-000000000007',
      '20000000-0000-4000-8000-000000000009'
    );
  exception when sqlstate '42501' then
    v_denied:=true;
  end;
  if not v_denied then
    raise exception 'tenant without digital-menu capability unexpectedly read branch inventory';
  end if;

  if has_function_privilege('anon','public.commercial_tenant_restaurant_branches_readonly(uuid,uuid)','EXECUTE') then
    raise exception 'anon unexpectedly has tenant branch inventory RPC execute';
  end if;
end
$branch_inventory$;
reset role;

-- All digital menu RLS assertions above must complete without exception.


-- Administrative notification ACL and owner-only send guard regression.
INSERT INTO auth.users(id,email,raw_user_meta_data) VALUES
 ('90000000-0000-4000-8000-000000000001','platform-owner@example.test','{"full_name":"Fixture Platform Owner"}'),
 ('90000000-0000-4000-8000-000000000002','staff@example.test','{"full_name":"Fixture Reports Staff"}');
INSERT INTO public.profiles(id,full_name,phone) VALUES
 ('90000000-0000-4000-8000-000000000002','Fixture Reports Staff','01000000000');
INSERT INTO public.platform_admins(user_id,note)
VALUES('90000000-0000-4000-8000-000000000001','disposable test owner');
INSERT INTO public.platform_admin_staff(user_id,permissions,is_active)
VALUES('90000000-0000-4000-8000-000000000002',array['reports.read'],true);
INSERT INTO public.maaref_notification_preferences(
 user_id,push_enabled,whatsapp_enabled,whatsapp_phone,whatsapp_consent_at
) VALUES('90000000-0000-4000-8000-000000000002',true,true,'01000000000',null);

DO $admin_notification_acl$
BEGIN
  IF has_function_privilege('anon','public.admin_list_notification_batches()','EXECUTE')
     OR has_function_privilege('anon','public.admin_search_notification_recipients(text)','EXECUTE')
     OR has_function_privilege('anon','public.admin_send_platform_notification(text,uuid,text,text,text,text,text[])','EXECUTE') THEN
    RAISE EXCEPTION 'anon unexpectedly retained administrative notification RPC execution';
  END IF;
  IF NOT has_function_privilege('authenticated','public.admin_list_notification_batches()','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.admin_search_notification_recipients(text)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.admin_send_platform_notification(text,uuid,text,text,text,text,text[])','EXECUTE') THEN
    RAISE EXCEPTION 'authenticated administrative notification RPC grants were not preserved';
  END IF;
  IF NOT has_function_privilege('service_role','public.admin_list_notification_batches()','EXECUTE')
     OR NOT has_function_privilege('service_role','public.admin_search_notification_recipients(text)','EXECUTE')
     OR NOT has_function_privilege('service_role','public.admin_send_platform_notification(text,uuid,text,text,text,text,text[])','EXECUTE') THEN
    RAISE EXCEPTION 'service_role administrative notification RPC grants were not preserved';
  END IF;
END
$admin_notification_acl$;

select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000002',false);
select set_config('test.platform_admin','false',false);
set role authenticated;
DO $admin_notification_staff$
DECLARE v_denied boolean:=false;
BEGIN
  BEGIN
    PERFORM public.admin_send_platform_notification(
      'user','90000000-0000-4000-8000-000000000002',null,
      'اختبار إشعار','يجب رفض الإرسال للموظف','/customer.html',array['in_app']
    );
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='غير مصرح لك بإرسال الإشعارات' THEN v_denied:=true; ELSE RAISE; END IF;
  END;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'reports.read staff member unexpectedly sent a platform notification';
  END IF;
END
$admin_notification_staff$;
reset role;

select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000001',false);
select set_config('test.platform_admin','true',false);
set role authenticated;
DO $admin_notification_owner$
DECLARE
  v_failed boolean;
  v_result jsonb;
  v_push integer;
  v_whatsapp integer;
  v_notifications integer;
BEGIN
  v_failed:=false;
  BEGIN
    PERFORM public.admin_send_platform_notification(
      null,'90000000-0000-4000-8000-000000000002',null,
      'عنوان صحيح','نص صحيح','/customer.html',array['in_app']
    );
  EXCEPTION WHEN OTHERS THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'NULL target type was accepted'; END IF;

  v_failed:=false;
  BEGIN
    PERFORM public.admin_send_platform_notification(
      'sector',null,null,'عنوان صحيح','نص صحيح','/customer.html',array['in_app']
    );
  EXCEPTION WHEN OTHERS THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'NULL target sector was accepted'; END IF;

  v_failed:=false;
  BEGIN
    PERFORM public.admin_send_platform_notification(
      'user','90000000-0000-4000-8000-000000000002',null,
      'عنوان صحيح','نص صحيح','//outside.example',array['in_app']
    );
  EXCEPTION WHEN OTHERS THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'external protocol-relative notification target was accepted'; END IF;

  v_failed:=false;
  BEGIN
    PERFORM public.admin_send_platform_notification(
      'user','90000000-0000-4000-8000-000000000002',null,
      'عنوان صحيح','نص صحيح','/customer.html',array['email']
    );
  EXCEPTION WHEN OTHERS THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'unsupported notification channel was accepted'; END IF;

  v_result:=public.admin_send_platform_notification(
    'user','90000000-0000-4000-8000-000000000002',null,
    'اختبار إشعار','إشعار تجريبي من مسؤول المنصة','/customer.html',
    array['in_app','push','whatsapp']
  );
  IF v_result->>'success' IS DISTINCT FROM 'true'
     OR v_result->>'recipient_count' IS DISTINCT FROM '1'
     OR v_result->>'notification_count' IS DISTINCT FROM '1'
     OR v_result->>'push_jobs' IS DISTINCT FROM '1'
     OR v_result->>'whatsapp_jobs' IS DISTINCT FROM '0' THEN
    RAISE EXCEPTION 'owner notification result did not match consent-aware channel expectations: %',v_result;
  END IF;
  SELECT count(*) INTO v_notifications FROM public.maaref_notifications
  WHERE user_id='90000000-0000-4000-8000-000000000002'
    AND payload->>'source'='admin';
  SELECT count(*) INTO v_push FROM public.maaref_notification_jobs j
  JOIN public.maaref_notifications n ON n.id=j.notification_id
  WHERE n.user_id='90000000-0000-4000-8000-000000000002'
    AND n.payload->>'source'='admin' AND j.channel='push';
  SELECT count(*) INTO v_whatsapp FROM public.maaref_notification_jobs j
  JOIN public.maaref_notifications n ON n.id=j.notification_id
  WHERE n.user_id='90000000-0000-4000-8000-000000000002'
    AND n.payload->>'source'='admin' AND j.channel='whatsapp';
  IF v_notifications<>1 OR v_push<>1 OR v_whatsapp<>0 THEN
    RAISE EXCEPTION 'admin notification persistence or WhatsApp consent gating failed';
  END IF;
END
$admin_notification_owner$;
reset role;

DO $admin_notification_notice$ BEGIN RAISE NOTICE 'administrative notifications: anon revoked, authenticated/service_role preserved, reports.read staff denied, owner send and consent-aware channels passed'; END $admin_notification_notice$;

-- Verify inherited PUBLIC EXECUTE is removed, not only a direct anon grant.
DO $admin_notification_acl$
BEGIN
  IF has_function_privilege('anon','public.admin_list_notification_batches()','EXECUTE')
     OR has_function_privilege('anon','public.admin_search_notification_recipients(text)','EXECUTE')
     OR has_function_privilege('anon','public.admin_send_platform_notification(text,uuid,text,text,text,text,text[])','EXECUTE') THEN
    RAISE EXCEPTION 'anonymous execution remains available through a direct or inherited grant';
  END IF;
  IF NOT has_function_privilege('authenticated','public.admin_list_notification_batches()','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.admin_search_notification_recipients(text)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.admin_send_platform_notification(text,uuid,text,text,text,text,text[])','EXECUTE') THEN
    RAISE EXCEPTION 'authenticated notification RPC execution was not preserved';
  END IF;
  IF NOT has_function_privilege('service_role','public.admin_list_notification_batches()','EXECUTE')
     OR NOT has_function_privilege('service_role','public.admin_search_notification_recipients(text)','EXECUTE')
     OR NOT has_function_privilege('service_role','public.admin_send_platform_notification(text,uuid,text,text,text,text,text[])','EXECUTE') THEN
    RAISE EXCEPTION 'service_role notification RPC execution was not preserved';
  END IF;
END
$admin_notification_acl$;


-- Standalone marketplace checkout is tested after trigger-count assertions so its
-- legitimate notification/timeline side effects cannot contaminate earlier baselines.
SET ROLE authenticated;
DO $standalone_checkout$
DECLARE
  v_request uuid;
  v_failed boolean:=false;
BEGIN
  PERFORM set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000001',false);
  v_request:=public.create_food_order_atomic_v2(
    '50000000-0000-4000-8000-000000000107',
    '10000000-0000-4000-8000-000000000001',
    '20000000-0000-4000-8000-000000000007',
    'Fixture Customer','01012345678','12 Standalone Street, Building 4',
    30.1,31.2,'Cairo',
    '[{"menu_item_id":"40000000-0000-4000-8000-000000000012","quantity":1,"variant_name":"السعر الأساسي","addons":[]}]'::jsonb,
    'standalone marketplace checkout'
  );
  IF v_request IS NULL
     OR NOT private.fixture_handoff_matches(v_request,'Cairo',30.1,31.2) THEN
    RAISE EXCEPTION 'standalone marketplace checkout did not atomically create order and handoff';
  END IF;

  PERFORM set_config('maaref.delivery_orders_enabled','false',false);
  v_failed:=false;
  BEGIN
    PERFORM public.create_food_order_atomic_v2(
      '50000000-0000-4000-8000-000000000109',
      '10000000-0000-4000-8000-000000000001',
      '20000000-0000-4000-8000-000000000007',
      'Fixture Customer','01012345678','12 Standalone Street, Building 4',
      30.1,31.2,'Cairo',
      '[{"menu_item_id":"40000000-0000-4000-8000-000000000012","quantity":1,"variant_name":"السعر الأساسي","addons":[]}]'::jsonb,
      'standalone checkout disabled feature'
    );
  EXCEPTION WHEN SQLSTATE '55000' THEN v_failed:=true;
  END;
  IF NOT v_failed THEN RAISE EXCEPTION 'standalone marketplace checkout bypassed disabled delivery_orders feature'; END IF;
END
$standalone_checkout$;
RESET ROLE;
